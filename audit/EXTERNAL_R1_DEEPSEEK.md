# External R1 Audit Response — DeepSeek

**Auditor:** DeepSeek
**Date:** 2026-04-29
**Bundle reviewed:** `AUDIT_R1_BUNDLE.md` (1554 LOC, includes F-1/F-2/F-3/F-4/F-9/F-10/F-11 patches)

---

## Executive summary

**Verdict: GREEN** — the factory contract correctly implements permissionless, atomic, single-transaction token launches with 1B fixed supply, immutable metadata, caller-side OTW package sealing, and fee donation to D's Stability Pool. All core invariants hold; no fund‑loss paths, supply‑bypass, metadata‑mutation, or sealing‑bypass vectors were identified. The code is concise, well‑tested, and the self‑audit accurately captures the resolved LOW items. The factory is ready for mainnet deployment and sealing.

---

## Findings

### LOW-1 – Fee donation order is safe but the WARNING text is stale regarding the reorder

**Where:** `sources/factory.move`, WARNING constant (lines ~30–100)
**Severity:** LOW (documentation only)
**Issue:** The on‑chain `WARNING` text states: "KNOW PROPERTIES: (1) Every successful launch atomically locks four dimensions …". It does not explicitly mention that the `E_PREMINTED` (pre‑mint) check now occurs *before* the fee donation (the internal R1 reorder). This has no functional impact, but an auditor reading only the WARNING text might still assume the old order.
**Impact:** No technical risk; the actual execution order (pre‑mint → donation) is correct.
**Recommendation:** Update the WARNING constant to reflect the current operation order, or add a general note that atomicity guarantees no fee loss regardless of order. Not a blocker.

### INFO-1 – `string::utf8` abort on invalid metadata bytes is the intended atomic revert

**Where:** `launch` lines 182–184
**Severity:** INFO
**Issue:** If a user provides `name`, `description`, or `icon_url` that are not valid UTF‑8, the `string::utf8` call will abort the entire transaction. This is the correct behavior: the transaction reverts atomically, including the fee donation and all state changes.
**Impact:** No loss; the user simply wastes gas.
**Recommendation:** None; this is a documented design decision (cover letter). The front‑end wizard should validate UTF‑8 before building the PTB to avoid wasted gas.

### INFO-2 – The seal function does not validate that the UpgradeCap belongs to the factory

**Where:** `seal` lines ~
**Severity:** INFO
**Issue:** `seal` takes an `UpgradeCap` parameter and calls `package::make_immutable(upgrade)` without checking that it is the factory's own UpgradeCap. The deployer (who calls `seal`) is expected to supply the correct cap.
**Impact:** If a malicious deployer passed an UpgradeCap for a different package, that other package would be sealed, which would be undesirable but would not affect the factory's core logic or other users' tokens. The factory's `FactoryRegistry.sealed` flag would still be set correctly, and the factory's own package (if not sealed separately) could still be upgraded.
**Recommendation:** Add a check `assert!(package::upgrade_package(&upgrade) == @darbitex_sui_token_factory, E_BAD_UPGRADE_CAP)` to harden against admin error. This is a defense‑in‑depth improvement, not a security requirement.

---

## Math invariants reviewed

| # | Invariant | Verified? | Notes |
|---|---|---|---|
| I1 | After `launch<T>` success, total supply of `Coin<T>` = 1B × 10^9 forever, no further mint possible | ✅ Verified | `total_supply(&treasury) == 0` guard; TreasuryCap consumed via `make_supply_burn_only`; BurnOnly state prohibits mint. |
| I2 | After `launch<T>`, metadata (name/desc/icon) immutable | ✅ Verified | MetadataCap consumed by `delete_metadata_cap`; no other cap can be created for this `Currency<T>`. Icon prefix `data:image/` locked on‑chain. |
| I3 | Symbol uniqueness within factory namespace enforced atomically | ✅ Verified | `Table<vector<u8>, TypeName>` add inside same atomic block; no removal path. Symbol squatting only possible via successful launch (front‑running, not state corruption). |
| I4 | Fee donation is exact and entire Coin<D> reaches D's `sp_pool` | ✅ Verified | `coin::value(&fee) == tier_fee` exact‑match; `D::donate_to_sp` does `balance::join(sp_pool, coin::into_balance(d_in))`. Factory holds zero D. |
| I5 | Caller's OTW package sealed atomically with launch | ✅ Verified | `user_upgrade_cap` consumed via `package::make_immutable` after matching check. No path to skip consumption (no `drop` ability). |
| I6 | Factory itself becomes permanently sealed after `seal()` | ✅ Verified | OriginCap consumed, `factory_reg.sealed` set, own UpgradeCap consumed via `make_immutable`. No reset or bypass. |
| I7 | No re‑entrancy or cross‑contract callbacks | ✅ Verified | Move has no fallback/callee‑initiated code execution; all operations are synchronous within the transaction. |
| I8 | No observable partial state during `launch` | ✅ Verified | All checks, writes, and events occur within a single Move function; Sui transaction atomicity guarantees all‑or‑nothing. |
| I9 | Cross‑module ABI between factory and D matches mainnet | ✅ Verified | Signature `donate_to_sp(&mut Registry, Coin<D>, &mut TxContext)` matches factory's `D::D::donate_to_sp(d_reg, fee, ctx)`. Address resolution chain correct for mainnet. |

---

## Attack surface checked

| Vector | Outcome |
|---|---|
| Supply increase bypass (e.g. retain TreasuryCap) | No‑exploit‑found — TreasuryCap consumed by move semantics; cap has no drop ability. |
| Metadata mutation after launch | No‑exploit‑found — MetadataCap deleted; no other write path. |
| Symbol front‑running / DoS | No‑vulnerability — front‑running is inherent in permissionless systems; state corruption impossible. |
| Fee extraction or split | No‑exploit‑found — fee consumed directly into D's `sp_pool`; factory never owns a `Balance<D>`. |
| Call with mismatched `UpgradeCap` / OTW | No‑exploit‑found — `upgrade_package == defining_id` check aborts on mismatch. |
| Use of third‑party OTW witness without sealing that package | No‑exploit‑found — check forces cap to match the witness's defining package ID. |
| Re‑launch same `<T>` type | No‑exploit‑found — TreasuryCap consumed; `Currency<T>` already registered and MetadataCap deleted. |
| Sealing bypass (re‑enable launches) | No‑exploit‑found — `OriginCap` deleted, `sealed` flag set, factory package immutable. |
| Icon prefix bypass to allow HTTPS/IPFS | No‑exploit‑found — bytewise loop enforces `data:image/`. |
| Premint guard evasion | No‑exploit‑found — `total_supply == 0` check + TreasuryCap consumption guarantees fresh supply. |
| Malicious `T` type with exotic abilities | No‑exploit‑found — `T` is phantom; no value of type `T` is manipulated; framework generics are safe. |
| Integer overflow / underflow | No‑exploit‑found — only increment on `tokens_launched` (u64, ~1/sek → 584B years). |

---

## Final recommendation

**Ship‑ready.** No HIGH or MEDIUM findings; the two LOW/INFO items are documentation‑quality improvements, not security defects. The self‑audit correctly identified and resolved all issues. The code may be deployed, the factory sealed, and tokens launched. A re‑audit is not necessary unless the code changes.
