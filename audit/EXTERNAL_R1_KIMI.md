# External R1 Audit Response — Kimi

**Auditor:** Kimi
**Date:** 2026-04-29
**Bundle reviewed:** `AUDIT_R1_BUNDLE.md` (1554 LOC, includes F-1/F-2/F-3/F-4/F-9/F-10/F-11 patches)

---

## Executive summary

**Verdict: GREEN.** The Darbitex Sui Token Factory v0.1.0 correctly implements its specified threat model. No HIGH or MEDIUM findings were identified. The 4-dimension atomic seal (supply lock + metadata lock + namespace lock + caller package immutability) is sound, fee routing is exact and complete, and the cross-module ABI to D mainnet matches verbatim. One LOW finding on validation ordering and two INFO observations on operational assumptions are noted below.

---

## Findings

### LOW-1 Non-optimal validation ordering in `launch<T>`
**Where:** `launch<T>` (L175–L182 per state-machine reference)
**Severity:** LOW
**Issue:** `package::make_immutable(user_upgrade_cap)` (L175) and `D::D::donate_to_sp(d_reg, fee, ctx)` (L177) execute before fallible `string::utf8` conversions for `name`, `description`, and `icon_url` (L182–L184). While Sui transaction atomicity guarantees that an abort at L182+ rolls back L175–L180 entirely (no partial state commit), this ordering violates the defensive pattern of validating all user inputs before any irreversible state mutation.
**Impact:** A caller who accidentally supplies invalid UTF-8 in name, description, or icon_url will pay gas for a tx that fails after their UpgradeCap and fee were logically consumed and then reverted. No fund loss occurs, but UX/debuggability is slightly degraded.
**Reproduction:** Pass `name = vector[0xff, 0xff]` (invalid UTF-8) to `launch<T>` with otherwise valid inputs. Tx aborts at `string::utf8` after `make_immutable` and `donate_to_sp` were executed in the Move VM and then rolled back.
**Recommendation:** Move all `string::utf8` calls (and any other fallible input sanitization) to the top of `launch<T>`, immediately after the byte-length checks and before `package::make_immutable`.

### INFO-1 Pre-seal factory upgrade window
**Where:** `init()` and `seal()`
**Severity:** INFO
**Issue:** Between deployment and the deployer invoking `seal()`, the factory package retains its own `UpgradeCap` (held by the deployer). During this window, the deployer could theoretically upgrade the factory to introduce admin functions, fee extraction, or symbol-table removal.
**Impact:** Users who launch before `is_sealed() == true` trust the deployer's honesty in this window.
**Reproduction:** N/A — design-time property.
**Recommendation:** Documented sufficiently in `read_warning()` and the cover letter. Users should verify on-chain that `factory::is_sealed(reg) == true` before constructing a launch PTB. No code change required.

### INFO-2 UTF-8 validation relies on framework abort code
**Where:** `launch<T>` L182–L184
**Severity:** INFO
**Issue:** Invalid UTF-8 bytes in `name`, `description`, or `icon_url` trigger the native `std::string` abort rather than a factory-specific error code (e.g., `E_INVALID_UTF8`). This makes off-chain debugging marginally harder because the abort code comes from the framework, not the factory module.
**Impact:** Slightly worse developer experience; no security impact.
**Reproduction:** Pass non-UTF-8 bytes to `name` and observe framework abort instead of factory error.
**Recommendation:** If desired, add an explicit `string::try_utf8` wrapper or pre-validate UTF-8 with a factory error code. Acceptable to leave as-is.

---

## Math invariants reviewed

| Invariant | Status |
|---|---|
| `TOTAL_SUPPLY == 1_000_000_000 * 10^9 == 1e18` | ✅ Verified |
| `REQUIRED_DECIMALS == 9` enforced at entry | ✅ Verified |
| `coin::value(&fee) == tier_fee` exact match, no remainder | ✅ Verified |
| `coin::total_supply(&treasury) == 0` pre-mint guard | ✅ Verified |
| `treasury` consumed by `make_supply_burn_only` → supply can only decrease | ✅ Verified |
| `metadata_cap` consumed by `delete_metadata_cap` → no further metadata writes | ✅ Verified |
| `table::add` atomic with `launch` → symbol uniqueness per factory namespace | ✅ Verified |
| `tokens_launched` u64 overflow infeasible (584B years at 1 Hz) | ✅ Verified |
| `symbol` bytes ∈ [0x21, 0x7E] (printable ASCII, no space) | ✅ Verified |
| `icon_url` prefix `data:image/` byte-exact match | ✅ Verified |
| Fee donated entirety to `D::Registry.sp_pool` via `donate_to_sp` | ✅ Verified |
| `package::upgrade_package(&user_upgrade_cap) == object::id_from_address(type_name::defining_id<T>())` | ✅ Verified |

---

## Attack surface checked

| Vector | Result |
|---|---|
| **1. Fund-loss path** — caller loses D fee without receiving 1B coin | No exploit found. Sui tx atomicity ensures abort at any step reverts `donate_to_sp` and `make_immutable`. |
| **2. Symbol squatting / DoS** — spam or race to lock symbols | No exploit found. Each launch requires unique OTW + D fee. Shared-object consensus serializes racers; `table::contains` check prevents collision. |
| **3. Pre-mint guard correctness** — `total_supply == 0` bypass | No exploit found. TreasuryCap is consumed by `make_supply_burn_only`; no second mint path exists. |
| **4. Metadata immutability** — update name/desc/icon after launch | No exploit found. `MetadataCap` is deleted; framework `set_*` requires live cap. |
| **5. Supply state lock** — mint after `make_supply_burn_only` | No exploit found. `TreasuryCap` consumed by-value; no cap = no mint. |
| **6. Fee accounting** — partial leak or skim | No exploit found. Exact `==` check + `coin::into_balance` consumes full coin. |
| **7. Cross-module ABI mismatch** — `D::donate_to_sp` signature | ✅ Verified exact match against provided D mainnet source. |
| **8. Re-entry / callback** — malicious T destructor | No exploit found. T is phantom; no T-valued locals are constructed or dropped in `launch`. |
| **9. Atomicity assumptions** — partial commit window | No exploit found. Sui Move VM provides tx-level atomic rollback. |
| **10. Generic T abuse** — weird abilities/witnesses | No exploit found. All caps are framework-generated and type-checked against T. |
| **11. Sealing irreversibility** — re-enable launches after seal | No exploit found. `OriginCap` deleted; `sealed` bool has no unsetter. |
| **12. OriginCap bypass** — mint second OriginCap | No exploit found. Only created in `init`; no public constructor. |
| **13. UpgradeCap skip** — launch without consuming caller's UpgradeCap | No exploit found. By-value param with `key` only (no `drop`); compiler forces consumption via `make_immutable`. |
| **14. Cross-cap mismatch** — UpgradeCap for different package than T | No exploit found. `upgrade_package` vs `defining_id<T>` bind is cryptographically exact. Upgraded packages naturally fail (UpgradeCap points to new pkg, `defining_id` points to original), which is a desirable safety property. |

---

## Final recommendation

**Ship-ready.** No blockers. The contract should be sealed immediately after deployment smoke tests. Users should be instructed to verify `factory::is_sealed()` on-chain before submitting a launch PTB.
