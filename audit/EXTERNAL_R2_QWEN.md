# External R2 Audit Response — Qwen

**Auditor:** Qwen
**Date:** 2026-04-29
**Bundle reviewed:** `AUDIT_R2_BUNDLE.md` (660 LOC, post-F-14, post-testnet)

---

## Executive summary
**Verdict: GREEN** — The F-14 fix correctly resolves the production `seal()` abort by replacing compile-time address literals with runtime type-metadata resolution. All R1 consolidation items (F-9, F-11, F-13) remain intact and correctly ordered. The 39/39 test suite passes, and testnet on-chain evidence confirms successful deployment and sealing. The factory is production-ready.

## Findings (R2-scope only)
*No new findings.* The F-14 patch is sound, correctly typed, and fully mitigates the Sui CLI address-substitution limitation. No other `@<named_addr>` literals exist in the source logic that would suffer the same compile-time-bake vs runtime-divergence bug. UTF-8 early validation (F-13) correctly uses `string::try_utf8` to abort before fee donation, eliminating the previous MEDIUM concern.

## F-14 verdict
**✅ `defining_id<OriginCap>()` is correct as a runtime self-reference.**
- `std::type_name::defining_id<T>()` is a native Move VM function that queries on-chain type metadata. For `OriginCap` (defined in this exact module), it deterministically returns the factory's published package ID at runtime, completely independent of `Move.toml` placeholder substitution.
- Type alignment is valid: `package::upgrade_package(&upgrade)` returns `ObjectID`, and `object::id_from_address(type_name::defining_id<OriginCap>())` returns `ObjectID`. The equality check compiles and executes correctly.
- **Other `@addr` literals:** Scanned the full R2 source. Zero additional `@<named_addr>` literals exist in assertion logic or state transitions. The only named address usage is in `use D::D::{...}`, which the Sui compiler resolves safely via the dependency manifest chain. No further migration is required.

## Carryover from R1
- **F-9 (OTW package sealing):** ✅ `package::make_immutable(user_upgrade_cap)` remains in `launch<T>`, consuming the cap by-value.
- **F-11 (Cross-cap mismatch):** ✅ `cap_pkg == type_pkg` binding using `defining_id<T>()` is intact.
- **F-13 (UTF-8 early validation):** ✅ `string::try_utf8` checks are correctly placed before `donate_to_sp`, preventing fee loss on malformed inputs.
- **Atomicity & TOCTOU dismissal:** I concur with the R2 bundle's correction. Sui's shared-object execution model serializes conflicting transactions at consensus, and the VM guarantees full state rollback on abort. The previously flagged race condition (HIGH-1) and post-donation UTF-8 risk (MEDIUM-1) are confirmed false positives/resolved under Sui's execution semantics. R1 verdict converges to **GREEN**.

## Final recommendation
**Ship-ready for mainnet deployment.** No additional fixes or re-audits are required. The contract satisfies all stated invariants, the F-14 production bug is permanently resolved, and the testnet rehearsal provides cryptographic evidence of correct `seal()` and `launch<T>` behavior under live network conditions. Proceed with multisig publish.
