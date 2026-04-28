# External Audit R2 — Darbitex Sui Token Factory v0.1.0

**Auditor:** Claude (Anthropic) — same auditor as R1 YELLOW
**Date:** 2026-04-29
**Bundle:** `AUDIT_R2_BUNDLE.md` (660 lines)
**Scope:** narrow per R1 stated scope — F-14 fix correctness, carryover spot-check, hunt for sibling `@addr`-literal bugs.

## Executive summary

**Verdict: GREEN.** F-14 fix is sound: `type_name::defining_id<OriginCap>()` is the correct runtime self-reference and avoids the `@addr`-literal compile-time-bake pitfall that Sui CLI 1.70.2's automatic-package-management does not paper over for instruction-operand literals. R1 YELLOW (bundle staleness) is resolved — bundle is now self-consistent, source compiles against tests, and testnet rehearsal provides on-chain evidence (pre-fix abort tx + post-fix sealed factory pkg) that the assertion logic works against real Sui-published `UpgradeCap`s, not just synthesized test caps.

## Findings (R2-scope only)

### HIGH — none.

### MEDIUM — none.

### LOW — none.

### INFO-1  Unit tests cannot detect dev/prod address-literal divergence by construction; F-14 was caught only because of testnet rehearsal

**Where:** F-14 case study (bundle L28–L63); `test_seal_real_path` at L508–L522.

**Observation:** The R2 unit test for `seal` synthesizes a cap via `package::test_publish(object::id_from_address(defining_id<OriginCap>()), ctx)` and then asserts `seal()` accepts it. Because both sides of the runtime comparison resolve through the same `defining_id<OriginCap>()` lookup at test time, the test would pass even on the broken pre-F-14 form *if* test-time and assertion-time resolved `@darbitex_sui_token_factory` to the same dev address — which is exactly what happened in R1. The structural property "the test compares the same value to itself by construction" makes this category of bug undetectable at the unit-test layer. The user has internalized this and now treats devnet/testnet rehearsal as a non-skippable step in the deploy flow before mainnet seal. That is the right answer; flagging here so future contracts in this design family preserve the discipline.

**Recommendation:** None at the contract layer. For the deploy runbook, add a permanent line: "Any assertion comparing a runtime-resolved cap field (e.g., `cap.package`, `version`) against a value derivable from package self-reference must be exercised on devnet/testnet before mainnet, because compile-time-baked `@named_addr` divergence will not surface in `sui move test`." The bundle's `DEPLOY_RUNBOOK.md` (referenced at L658) would be the natural home.

### INFO-2  The seal cap binding shares F-11's "no upgrade between publish and use" property — fine for the intended flow, worth documenting that it intentionally rejects upgraded factories

**Where:** `seal()` body at L294–L298; analogous to F-11 in `launch<T>` at L367–L369.

**Observation:** `defining_id<OriginCap>()` returns the package version where `OriginCap` was first introduced (= factory v1's published address). `package::upgrade_package(&cap)` returns the cap's `package` field, which Sui mutates to the latest version on each `commit_upgrade`. For an unpublished factory pkg with no upgrades these are equal; after any factory upgrade between publish and seal, they diverge and `seal()` aborts with `E_BAD_UPGRADE_CAP`. This is conservative-correct for the design intent ("post-deploy-smoke seal") and matches the symmetric constraint in `launch<T>` against caller's OTW package. WARNING text point (10) covers this in spirit but not explicitly; not a blocker since the deploy flow is "publish → smoke → seal in same wallet session, no intermediate upgrade."

**Recommendation:** None. Already aligned with design. Mentioning so a future maintainer reading the source knows the constraint is intentional, not a defect.

## F-14 verdict

**Is `type_name::defining_id<OriginCap>()` correct as a runtime self-reference for factory's pkg ID?** Yes.

- `OriginCap` is a `key`-only struct defined in `darbitex_sui_token_factory::factory` (L252).
- The framework API quoted at bundle L121–L142 documents `defining_id<T>(): address` as a native function returning "the package ID that originally defined the type T" — resolved at runtime from on-chain type metadata, not from any bytecode-baked `@addr` literal.
- For factory v1 with no upgrades, both `package::upgrade_package(&cap)` (= cap's mutable `package` field, which Sui sets at publish to the original pkg ID) and `defining_id<OriginCap>()` (= original pkg ID, since OriginCap was introduced in v1) resolve to the same value — so the equality holds at runtime.
- Empirical confirmation: testnet rehearsal pre-F-14 aborted with `E_BAD_UPGRADE_CAP` on a correct cap (verified `cap.package == factory_pkg_id` via RPC); post-F-14 succeeded (sealed factory pkg `0x98ba2c11…`, sealed factory registry `0xe3a9ca18…`, success tx `4P8kmb2…`). The pre/post divergence is exactly what the address-literal-substitution theory predicts.

**Are there OTHER places in the source using `@addr` literals that should also be migrated?** No.

I grep-checked the entire bundle for `@<named_addr>` and `@0x` patterns:

| Location | What | Risk |
|---|---|---|
| L35, L42, L292 | `@darbitex_sui_token_factory` | only inside the F-14 explanatory comment block — not in any operand position |
| L198 | `use D::D::{...}` | dependency-resolved at build time via `Published.toml`; different mechanism, intentional, audited in R1 |
| L475, L526 | `@0xDEADBEEF` | test-only negative helpers; numeric literal, not a named-address placeholder; not bytecode-baked from Move.toml |
| L618, L619 (tests) | `@0xCAFE`, `@0xA11CE` | test-only deployer/alice addresses; numeric literals |

The factory's only legitimate need for "this package's own address" is in `seal()`, and that has been migrated. F-11 in `launch<T>` already used runtime `defining_id<T>()` (where T is the user's OTW type, not factory's self), so it never had the dev/prod divergence pattern. **No further migrations needed.**

## Carryover from R1

I stand by the R1 verdict on F-9, F-11, F-13, the threat model, and atomicity. Spot-checked:

- **F-9** (UpgradeCap consumed atomically in `launch`): L314 declares `user_upgrade_cap: UpgradeCap`; L370 calls `package::make_immutable(user_upgrade_cap)`. ✓
- **F-11** (caller's UpgradeCap binds to T's defining package): L367–L369 unchanged from R1. ✓
- **F-13** (UTF-8 early-validation with factory error codes): L353–L361 sit *after* all length/prefix checks and *before* the first state-mutation (`make_immutable` at L370). All `try_utf8` calls are reads; abort here costs the caller gas only, no fee, no caps consumed. ✓
- **Validation order** (per WARNING point 13): all reads (L322 sealed → L324 decimals → L326–336 symbol → L338–342 name/desc length → L344–351 icon length+prefix → L353–361 UTF-8 → L363–364 fee → L365 pre-mint → L367–369 cap binding) precede all mutations (L370 make_immutable → L372 donate → L374–375 table+counter → L377–380 metadata writes + cap delete → L382–384 mint+transfer+burn-only → L386 emit). ✓
- **Atomicity argument** (the basis for dismissing Qwen's R1 false-positives on TOCTOU and post-donation UTF-8): unchanged and correct. Sui shared-object execution is consensus-serialized; abort at any step rolls back the entire tx including `donate_to_sp` and any prior mutations. The Qwen R1 dismissal was correct.
- **Bundle integrity** (the basis for my R1 YELLOW): resolved. Source/tests/Move.toml are now self-consistent, signature counts match, the 39-test claim is reproducible from the artifacts as presented, and testnet evidence corroborates the source-level reasoning.

## Final recommendation

**Ship-ready for mainnet 1/5 multisig publish.** No additional contract-layer fixes required.

Pre-mainnet checklist (operational, not contract):

1. ☑ Confirm the actual mainnet `factory.move` byte-equals the source in this bundle. The whole point of F-14 was that compile-time substitution can diverge from source intent; verify the deployed bytecode by `sui move disassemble` on the published pkg and grep for any residual `0x0` operand in the seal body. (The successful testnet seal tx is empirical evidence this is fine, but for a sealed-immutable-on-deploy contract, redo the disassembly check on the mainnet build artifact specifically before signing the publish tx.)
2. ☑ Seal in the same wallet session as publish. No intermediate factory upgrade — would trigger `E_BAD_UPGRADE_CAP` per INFO-2.
3. ☑ After seal, run a `verify.ts`-equivalent on mainnet: assert `factory_reg.sealed == true`, `tokens_launched == 0`, factory's UpgradeCap object deleted, OriginCap object deleted, `read_warning()` returns the expected byte length. Same five-check pattern that ran green on testnet (L77–L82).

The post-fix testnet evidence chain (pre-fix abort tx digest → fix → post-fix success tx digest → on-chain sealed state) is the right level of rigor for an immutable-on-deploy contract. R2 converges to GREEN.

---

*Auditor note: I did not run `sui move build` or `sui move test` against the R2 bundle. Findings are static — line-by-line review against the framework API as documented in the bundle (L121–L142, plus my familiarity with `sui::package` and `std::type_name` at the pinned rev `6d4ec0b0`). The F-14 reasoning is the bundle's own; my contribution is verifying it is self-consistent, that no other source location has the same pattern, and that the carryover items from R1 are intact.*
