# External R1 Audit Response — Qwen

**Auditor:** Qwen
**Date:** 2026-04-29
**Bundle reviewed:** `AUDIT_R1_BUNDLE.md` (1554 LOC, includes F-1/F-2/F-3/F-4/F-9/F-10/F-11 patches)

---

## Executive summary
**Verdict: YELLOW** — The factory is well-designed with strong atomicity guarantees and comprehensive validation, but contains one HIGH-severity race condition vulnerability where concurrent launch attempts for the same symbol can cause the losing transaction to lose its D fee without receiving a token. This fund-loss path should be resolved before mainnet deployment. All other audited surfaces (metadata immutability, supply locking, fee routing, sealing irreversibility) are correctly implemented.

---

## Findings

### HIGH-1 Race condition on symbol registration causes fund loss
**Where:** `sources/factory.move:177-179` (fee donation before symbol table insertion)

**Severity:** HIGH

**Issue:** Time-of-check-time-of-use (TOCTOU) vulnerability in symbol uniqueness enforcement. Two concurrent transactions can both pass the `!table::contains` pre-check (L147) before either executes `table::add` (L179). Since `D::D::donate_to_sp` (L177) executes *before* symbol registration, the transaction that loses the race (aborts at `table::add` due to duplicate key) will have already irrevocably donated its fee to D's Stability Pool.

**Impact:** A user attempting to launch a token with symbol "PEPE" concurrently with another user can lose their entire D fee (0.1–1000 D depending on symbol length) without receiving their 1B-token allocation. The fee is permanently locked in D's ownerless SP with no refund path.

**Reproduction:**
```move
// Attacker A and B both prepare launch<T> with symbol b"PEPE"
// Both txs read factory_reg.symbols concurrently: !contains(b"PEPE") → true
// Tx A: donate_to_sp(fee_A) → succeeds
// Tx B: donate_to_sp(fee_B) → succeeds
// Tx A: table::add(b"PEPE", ...) → succeeds
// Tx B: table::add(b"PEPE", ...) → ABORT (duplicate key)
// Result: Tx B user loses fee_B, no token minted
```

**Recommendation:** Reorder state mutations so symbol registration occurs *before* fee donation:
```move
// Move these BEFORE donate_to_sp:
table::add(&mut factory_reg.symbols, sym_bytes, type_name::with_defining_ids<T>());
factory_reg.tokens_launched = factory_reg.tokens_launched + 1;

// Then donate fee (now safe: symbol is already claimed)
D::D::donate_to_sp(d_reg, fee, ctx);
```
This ensures that if `table::add` fails (for any reason), the fee has not yet been sent. Sui's optimistic concurrency control will still cause one tx to abort, but the aborting tx will retain its fee.

---

### MEDIUM-1 UTF-8 validation occurs after fee donation
**Where:** `sources/factory.move:182-184` (metadata writes via `string::utf8`)

**Severity:** MEDIUM

**Issue:** Name, description, and icon_url are validated for UTF-8 correctness only when passed to `coin_registry::set_*` functions, which internally call `string::utf8()`. This validation occurs *after* the fee has been donated to D's SP (L177). If a user submits invalid UTF-8 bytes, the transaction aborts post-donation, causing fee loss.

**Impact:** User loses D fee due to malformed UTF-8 input. While technically user error, the factory could provide better UX by validating UTF-8 before accepting payment.

**Reproduction:**
```move
// User submits name = b"\xFF\xFE" (invalid UTF-8)
// Launch passes all pre-checks
// donate_to_sp(fee) executes → fee consumed
// set_name(..., string::utf8(b"\xFF\xFE")) → ABORT
// Result: fee lost, no token
```

**Recommendation:** Add UTF-8 validation helpers before fee donation:
```move
// Add before L177:
assert!(string::is_utf8(&name), E_NAME_INVALID_UTF8);
assert!(string::is_utf8(&description), E_DESC_INVALID_UTF8);
assert!(string::is_utf8(&icon_url), E_ICON_INVALID_UTF8);
```
Note: This adds ~30 LOC but improves user protection. Alternatively, document this edge case prominently in `read_warning()`.

---

### LOW-1 No explicit error for unexpected table::add failure
**Where:** `sources/factory.move:179`

**Severity:** LOW

**Issue:** While `table::add` should not fail if the pre-check passed (barring the race condition in HIGH-1), the code does not handle unexpected framework errors from `table::add` with a custom error code. A framework-level abort would bubble up with a generic error, making debugging harder.

**Impact:** Minor operational friction if a framework bug or edge case causes `table::add` to fail unexpectedly. No fund loss beyond HIGH-1 scenario.

**Recommendation:** Consider wrapping table operations with explicit error handling if Sui framework evolves to expose more granular errors. Currently acceptable given framework maturity.

---

### LOW-2 WARNING constant size impacts deployment gas
**Where:** `sources/factory.move:62-89` (~2KB WARNING vector)

**Severity:** LOW

**Issue:** The `WARNING` constant embeds ~2KB of disclosure text on-chain. While this improves transparency, it increases package deployment gas costs and object storage fees for every caller of `read_warning()`.

**Impact:** Marginal increase in deployment cost (~0.001 SUI). No security impact.

**Recommendation:** Accept as intentional design trade-off for user disclosure. Consider splitting into multiple constants if gas optimization becomes critical.

---

### INFO-1 Self-audit missed HIGH-severity race condition
**Where:** `SELF_AUDIT_R1.md` (referenced in bundle)

**Severity:** INFO

**Issue:** The internal self-audit reported "0 HIGH / 1 MEDIUM resolved" but did not identify the symbol-registration race condition. This highlights the value of external review for concurrency edge cases.

**Impact:** None on contract behavior; process observation only.

**Recommendation:** Update internal audit checklist to include explicit TOCTOU/concurrency review for all shared-object state mutations.

---

### INFO-2 Exact-fee enforcement is intentional but user-facing
**Where:** `sources/factory.move:172`

**Severity:** INFO

**Issue:** The factory enforces `coin::value(&fee) == tier_fee` with no refund on overpay. This is documented as intentional, but users must pre-split D coins to exact amounts, adding frontend complexity.

**Impact:** UX friction; no security impact.

**Recommendation:** Ensure frontend wizard clearly communicates exact-fee requirement and provides PTB helpers for precise D splitting.

---

## Math invariants reviewed

| Invariant | Status | Notes |
|-----------|--------|-------|
| `TOTAL_SUPPLY = 1_000_000_000_000_000_000` (1B × 10⁹) | ✅ Verified | Hardcoded constant; minted exactly once per successful launch |
| `decimals(currency) == 9` | ✅ Verified | Checked at launch entry; locked at OTW init per framework |
| Symbol length ∈ [1, 32] bytes | ✅ Verified | Enforced via `E_SYMBOL_LEN` abort |
| Symbol byte ∈ [0x21, 0x7E] (printable ASCII excl. space) | ✅ Verified | Byte-wise loop validation |
| Icon prefix == `b"data:image/"` (11 bytes) | ✅ Verified | Byte-exact loop comparison |
| Fee == tier_fee (exact match) | ✅ Verified | No tolerance; intentional design |
| `treasury.total_supply == 0` pre-mint | ✅ Verified | Guarantees no prior minting via this cap |
| `tokens_launched` u64 counter | ✅ Verified | Overflow impossible in practice (584B years at 1 tx/sec) |

---

## Attack surface checked

| Vector | Result | Notes |
|--------|--------|-------|
| Fund-loss via fee donation before state commit | ❌ **Exploit-found** (HIGH-1) | Race condition on symbol registration |
| Symbol squatting via table corruption | ✅ No-exploit-found | Table is framework-managed; atomic add |
| Pre-mint guard bypass (mint → launch → mint) | ✅ No-exploit-found | `make_supply_burn_only` consumes TreasuryCap by value |
| Metadata mutation post-`delete_metadata_cap` | ✅ No-exploit-found | Framework requires live MetadataCap for writes |
| Supply increase post-`make_supply_burn_only` | ✅ No-exploit-found | TreasuryCap is only mint authority; consumed |
| Fee skim/partial leak | ✅ No-exploit-found | Factory never holds `Coin<D>`; pure pass-through |
| Cross-module ABI mismatch (D::donate_to_sp) | ✅ No-exploit-found | Signature alignment verified via Move.toml chain |
| Re-entry via T's drop/store callback | ✅ No-exploit-found | T is phantom; no T-typed value materialized in launch |
| Partial-commit state window | ✅ No-exploit-found | Sui tx atomicity guarantees all-or-nothing |
| Malicious T type bypassing validations | ✅ No-exploit-found | Type system enforces cap consistency; package ID binding |
| Re-enable launch post-`seal()` | ✅ No-exploit-found | `sealed` flag + consumed OriginCap + immutable package |
| OriginCap duplication | ✅ No-exploit-found | Created only in `init()`; no other creation path |
| UpgradeCap bypass (skip make_immutable) | ✅ No-exploit-found | By-value param + `key` ability forces consumption |
| Cross-cap mismatch (wrong package UpgradeCap) | ✅ No-exploit-found | `package::upgrade_package` vs `type_name::defining_id` binding |

---

## Final recommendation
**Block on HIGH-1 fix before mainnet deployment.**

The race condition enabling fund loss is a critical vulnerability that contradicts the factory's "zero rugpull surface" design goal. Implement the reorder fix (symbol registration before fee donation) and re-run the full test suite to confirm no regression.

After HIGH-1 resolution:
- ✅ Contract is ship-ready for mainnet
- ✅ All other invariants and attack surfaces are correctly defended
- ✅ Test coverage (30/30 passing) is comprehensive
- ✅ Self-audit documentation is thorough (aside from missed concurrency edge case)

**Re-audit scope post-fix:** Minimal — verify the reordered state mutations maintain atomicity and that no new TOCTOU windows are introduced. A 15-minute diff review suffices.

---

*Auditor note: This audit assumes Sui framework primitives (`coin`, `coin_registry`, `table`, `package`) behave as documented. The D stablecoin package (`0x898d83f0…`) is treated as immutable and correct per its own audit history. Frontend/UX concerns are out of scope per submission guidelines.*
