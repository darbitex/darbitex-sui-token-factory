# External Audit R1 — Darbitex Sui Token Factory v0.1.0

**Auditor:** Claude (Anthropic)
**Date:** 2026-04-29
**Bundle reviewed:** `AUDIT_R1_BUNDLE.md` (1554 lines)
**Scope:** Single-pass static review of factory source (245 LOC), test file (702 LOC), Move.toml dependency chain, D ABI cross-check, and threat model. No `sui move build` / `sui move test` execution (no Sui toolchain available in audit environment); all findings derive from line-by-line static analysis of the bundle artifacts.

## Executive summary

**Verdict: YELLOW** — block on test re-submission before code-level findings can be closed.

The factory source is structurally sound and the threat model is well-considered. The bundle, however, is internally inconsistent: every `factory::launch<T>(...)` call site in `tests/factory_tests.move` passes 10 positional arguments, while the source (L433–L445) defines 11 parameters with `user_upgrade_cap: UpgradeCap` in the 5th slot. Move has no named arguments — these calls would fail compilation with a type mismatch (`vector<u8>` where `UpgradeCap` is expected). This means either (a) the tests as shown would not compile against the source as shown, invalidating the "30/30 passed" claim, or (b) the bundle was hand-assembled from non-matching revisions. Either way, the most security-critical addition of v0.1.0 (Tier 3 / F-9, atomic UpgradeCap consumption) has zero verifiable test coverage in the submitted bundle. No HIGH-severity contract bugs were found in the source as written; one MEDIUM coverage gap and several LOW/INFO items follow.

## Findings

### HIGH-1 Test file does not match source signature; UpgradeCap defense untested

**Where:** `tests/factory_tests.move`, every `factory::launch<T>(...)` call site (e.g. L727–L738, L761–L767, L786–L790, L804–L808, L820–L825, L842–L846, L866–L871, L883–L887, L900–L904, L910–L914, L928–L932, L946–L950, L964–L968, L986–L990, L1005–L1010, L1028–L1032, L1044–L1049, L1061–L1066, L1080–L1084, L1096–L1100, L1112–L1116, L1132–L1136, L1156–L1160, L1187–L1191, L1221–L1225, L1249–L1253, L1280–L1284, L1290–L1294) vs `sources/factory.move` L433–L445.
**Severity:** HIGH
**Issue:** The launch function signature has 11 parameters; the 5th positional parameter is `user_upgrade_cap: UpgradeCap`. Every test in the bundle passes only 10 arguments, omitting the UpgradeCap entirely and shifting `name: vector<u8>` into the 5th position. Move uses positional arguments only — these calls would fail compilation at the first arity/type check with `vector<u8>` supplied where `UpgradeCap` is expected. The bundle's headline claim ("Test result: OK. Total tests: 30; passed: 30; failed: 0", L67) is therefore not reproducible from the artifacts provided.
**Impact:** Two scenarios, both serious:
1. *Tests pasted are stale (pre-F-9 fix), source pasted is post-F-9:* The mainnet build of v0.1.0 may actually lack the UpgradeCap consumption, in which case the Tier 3 guarantee ("caller's OTW package sealed atomically", asserted in WARNING text point (1) and at bundle L1448–L1454) is **not enforced on-chain**. Callers retain their UpgradeCaps and can upgrade their OTW packages later, breaking the prominent four-dimension atomic seal claim.
2. *Source pasted is post-F-9 and tests were not updated:* The defense exists in the working tree but has zero test coverage. The `E_UPGRADE_CAP_MISMATCH` abort (focus question #14) is not exercised by any test case. A future regression that weakens or removes this binding would not be caught by `sui move test`.

The auditor cannot distinguish between (1) and (2) from the bundle alone. For an immutable, sealed-on-deploy contract, this distinction matters; v0.1.0's headline security upgrade may or may not exist on-chain.
**Reproduction:** Copy `sources/factory.move` and `tests/factory_tests.move` verbatim from the bundle into a fresh project with the declared dependencies and run `sui move build`. Compilation will fail at the first `factory::launch<...>` call site in the test file with an arity/type error. Direct arity comparison of source L433–L445 (11 parameters, with `user_upgrade_cap: UpgradeCap` 5th) against test L727–L738 (10 arguments, with `b"Pepe Coin"` 5th) confirms statically.
**Recommendation:**
- Republish the bundle with the actual test file that compiles against the actual source. Stamp source/test commit hashes for traceability.
- Add explicit positive coverage: a test that publishes a sibling OTW package within `test_scenario`, captures its `UpgradeCap` from the publish receipt, and calls `launch<T>` with that cap. Assert success and assert that the resulting package is now immutable.
- Add explicit negative coverage: a test that constructs (in a `#[test_only]` helper) an `UpgradeCap` whose `package` field differs from `defining_id<T>()`, calls `launch<T>` with it, and `expected_failure(abort_code = factory::E_UPGRADE_CAP_MISMATCH)`.
- Until both exist, treat the v0.1.0 Tier 3 ("caller's OTW package sealed atomically") claim as unverified.

### MEDIUM-1 No test exercises the real `seal()` path

**Where:** `tests/factory_tests.move` L1167–L1204 (`test_seal_flips_state`, `test_seal_twice_aborts`, `test_launch_after_seal_aborts`); helper at `sources/factory.move` L558–L569.
**Severity:** MEDIUM
**Issue:** All three sealing tests use the `#[test_only]` helper `factory::test_seal_without_upgrade_cap`, which mutates `factory_reg.sealed = true` directly without consuming an `UpgradeCap` via `package::make_immutable`. The real `seal()` (source L416–L428) takes `upgrade: UpgradeCap` and calls `package::make_immutable(upgrade)`. The behavior of the real seal — whether `make_immutable` aborts cleanly when the UpgradeCap policy is already immutable, what happens if a wrong-package UpgradeCap is supplied (no defense in `seal()` analogous to L481–L483 in `launch`), the side-effects of `package::make_immutable` on the factory's own package — is not test-covered.
**Impact:** A regression in `seal()` (e.g., dropping the `make_immutable` call, mis-ordering the OriginCap deletion, failing to set `sealed=true` on a partial path) would not be caught by the test suite. The factory's "post-deploy-smoke seal" is the design's terminal state and the most consequential single transition; it should be the most-tested transition.

Additionally: `seal()` does not validate that the supplied `upgrade: UpgradeCap` belongs to the factory package itself. If the deployer accidentally (or maliciously, if the deployer wallet is compromised) supplies an UpgradeCap for a *different* package they control, that other package gets sealed and the factory pkg remains upgradeable. This is the same class of issue defended against in `launch()` at L481–L483 but is not defended against in `seal()`.
**Reproduction:** Inspect the test file — no test invocation of `factory::seal(...)` exists; only `factory::test_seal_without_upgrade_cap(...)` is called.
**Recommendation:**
- Add a test that publishes the factory in `test_scenario`, captures the UpgradeCap from the publish receipt, calls the real `factory::seal(origin_cap, &mut f_reg, upgrade_cap, ctx)`, and asserts both `is_sealed == true` and that subsequent `launch<T>` aborts with `E_FACTORY_SEALED`.
- Consider adding the same `cap_pkg == this_package_id` validation to `seal()` that `launch()` has at L481–L483, so a wrong-cap supply aborts rather than sealing the wrong package. The factory's own package ID can be obtained via `package::published_package(&factory_reg.id)` or by emitting it at init and storing in `FactoryRegistry`.

### MEDIUM-2 Bundle metadata inconsistencies erode audit-trail integrity

**Where:** Cover letter L6 vs build status L67; cover letter L6 vs L70.
**Severity:** MEDIUM
**Issue:** Two contradictions in the bundle's own self-reporting:
1. Cover letter (L6): `tests (full, 31 cases)` — Build output (L67): `Total tests: 30` — Test file as presented contains exactly 30 `#[test]`-annotated functions.
2. Cover letter (L6): self-audit `0 HIGH / 1 MEDIUM resolved / 5 LOW resolved / 4 INFO documented` — L70 (same bundle, four lines after the build output): self-audit `0 HIGH / 0 MEDIUM / 4 LOW (all resolved) / 4 INFO (documented)`.
**Impact:** An auditor cannot determine which numbers are canonical. Combined with HIGH-1, this strongly suggests the bundle was assembled by hand-merging files from different revisions without a final consistency pass. For a contract destined for `package::make_immutable` post-deploy, the audit trail IS the durable artifact — there will be no v0.1.1 to correct the record.
**Recommendation:** Regenerate the bundle via a single script that reads from the live tree (source files, test files, Move.toml chain, `git rev-parse HEAD`). Reconcile self-audit counts in `SELF_AUDIT_R1.md` to a single canonical statement. Stamp source/test commit hashes at the top of the bundle for reproducibility.

### LOW-1 `cap_pkg == type_pkg` check rejects legitimately-controlled-but-upgraded OTW packages

**Where:** `sources/factory.move` L481–L483.
**Severity:** LOW
**Issue:** `package::upgrade_package(&cap)` returns the *current* package address (i.e., the latest version after any prior `package::commit_upgrade` calls), while `type_name::defining_id<T>()` returns the *original* package address where T was defined. After any user-side package upgrade, these diverge. A user who published an OTW package, upgraded it (e.g., to add a sibling type or fix unrelated code), and then attempts to launch the original token type T via this factory will hit `E_UPGRADE_CAP_MISMATCH` even though they legitimately control the OTW package's lineage.
**Impact:** Niche but real DoS for users who upgrade their OTW package before launching. Not exploitable by third parties. Forces the same-tx-as-publish (or at least pre-upgrade) launch flow, which appears to be the intended UX, but this constraint is not documented in WARNING text or in the focus question #14 response. End users who hit this will see an opaque abort code with no on-chain explanation.
**Recommendation:** Either (a) accept as documented behavior and append to WARNING text point (1): "Caller's OTW package must not have been upgraded between OTW init and launch — UpgradeCap.package must still equal T's defining_id"; or (b) loosen the check to also accept an upgraded cap if the cap's original package id matches `defining_id<T>()`. Preference: (a) — preserves the stronger atomic-launch invariant and matches the design intent of "launch in same wallet session as publish".

### LOW-2 Verify `type_name::defining_id<T>(): address` exists in pinned framework rev

**Where:** `sources/factory.move` L482.
**Severity:** LOW
**Issue:** The source calls `type_name::defining_id<T>()` returning an `address`. In the canonical `std::type_name` API as known to this auditor, the standard accessors are `get<T>()`, `with_original_ids<T>()`, `with_defining_ids<T>()`, plus string-form helpers like `address_string()`. A direct `defining_id<T>(): address` convenience function is not part of the API surface this auditor is familiar with; it may be present in rev `6d4ec0b0…` but cannot be independently verified from the bundle alone (HIGH-1 prevents reproducible build verification).
**Impact:** If the function does not exist at the pinned rev, the source does not compile and the entire v0.1.0 bundle is invalid. Presumably the user has built it locally, so this is most likely a verification gap rather than a confirmed bug, but the bundle does not close the loop.
**Recommendation:** Include the relevant snippet from the pinned `std::type_name.move` in the bundle (analogous to how D's `donate_to_sp` is verbatim-quoted at L161–L170), or add a `sui move disassemble … | grep type_name` snippet to the verifiable claims section (L262–L274). One paragraph closes the loop.

### LOW-3 Late `string::utf8` validation consumes fee + UpgradeCap before failing

**Where:** `sources/factory.move` L491–L493 (`set_name`/`set_description`/`set_icon_url` calls).
**Severity:** LOW
**Issue:** Length and prefix validation at L462–L475 only checks byte counts and the literal `"data:image/"` prefix; UTF-8 well-formedness of `name`, `description`, and `icon_url` is not validated until `string::utf8(...)` is invoked inside the framework's `set_*` functions, which is *after* `package::make_immutable(user_upgrade_cap)` (L484) and `D::D::donate_to_sp(d_reg, fee, ctx)` (L486). A caller supplying invalid UTF-8 (e.g., a lone 0xC0 byte in `name`) triggers an abort from `std::string` rather than from the factory's `E_*` namespace.
**Impact:** Sui transaction atomicity rolls back all state including the donate and `make_immutable`, so no fund loss. But: (a) caller wastes gas on a deeply-aborted tx, and (b) the abort code surfaces as a generic framework error, complicating on-chain debugging and frontend error mapping. Already noted in "Issues considered & rejected" #5 — the user has chosen not to add explicit UTF-8 validation. Re-flagging here because the user's stated rationale ("reimplementing UTF-8 validation would add ~80 LOC of audit risk") understates a cheaper alternative: `std::string::try_utf8(...)` returns `Option<String>`; three calls before any value-consuming step add ~6 LOC and leverage the framework's existing UTF-8 implementation rather than reimplementing it.
**Recommendation:** Move three `std::string::try_utf8(...)` checks above L477 (the `tier_fee` computation), abort with new `E_NAME_UTF8` / `E_DESC_UTF8` / `E_ICON_UTF8` codes on `none`. Or accept current behavior and add "frontend should pre-validate UTF-8" to the WARNING text. Either is fine; current state is suboptimal UX without being a security defect.

### INFO-1 OriginCap is permanently bound to the deployer's address

**Where:** `sources/factory.move` L411 (init transfer); struct definition L384 (`key` only, no `store`).
**Severity:** INFO
**Issue:** `OriginCap` has only the `key` ability, and the only path that constructs and transfers it is `init` (sending to `ctx.sender()`). No public function in factory transfers OriginCap, and the lack of `store` ability means external callers cannot use `transfer::public_transfer` to relocate it. Consequently, OriginCap is locked to the deployer's address until consumed by `seal()`. If the deployer's keys are lost between deploy and seal, the factory remains permanently un-sealed (still operational; launches still work, but the upgrade path on the factory pkg itself remains open until `make_immutable` is called).
**Impact:** No fund-loss surface; design intent is "post-smoke seal", and an unsealed factory is a regression in the security posture promised by the cover letter ("destined to be sealed via `package::make_immutable` post-deployment-smoke"). The risk is operational, not contract-layer.
**Recommendation:** Either (a) add `transfer_origin_cap(origin: OriginCap, to: address)` that calls `transfer::transfer(origin, to)` — gives the deployer a key-rotation escape hatch before sealing; or (b) document in the deploy runbook that seal MUST happen in the same wallet session as deploy (no key rotation possible after init, before seal). Option (b) is simpler and matches the "no-admin-functions" philosophy; option (a) is operationally safer at the cost of one new public function.

### INFO-2 `data:image/svg+xml` is accepted; SVG can carry executable script

**Where:** `sources/factory.move` L470–L475 (icon prefix check); WARNING text point (4) at L357.
**Severity:** INFO
**Issue:** The prefix check accepts any `data:image/<subtype>;...` URI. `data:image/svg+xml;base64,<...>` is therefore valid. SVG documents can embed `<script>` elements; wallets that render token icons by inlining SVG (rather than treating them as opaque rasterized images) may execute arbitrary script in the wallet's icon-render context. This is a wallet-layer concern, not a factory-layer concern, but WARNING text point (4) frames `data:image/...` as "permanent on-chain icon that cannot rot via off-chain hosting failure or pin expiry" without flagging the SVG attack surface — and the WARNING is the on-chain user-facing disclosure.
**Impact:** Out of scope per cover letter ("Frontend wizards", "icon format choice ... not audit-correctable"). Noting for completeness because a phisher could deliberately register a token whose SVG icon includes wallet-targeting script, and the WARNING text does not call this out.
**Recommendation:** Either (a) extend WARNING text point (4) with a one-sentence note that SVG icons are accepted and may execute in wallets that inline-render them; or (b) reject `data:image/svg+xml` at the factory layer if the design does not want SVG. Pure design decision.

### INFO-3 WARNING constant is ~8 KB of immutable bytecode

**Where:** `sources/factory.move` L357 (single byte literal).
**Severity:** INFO
**Issue:** The WARNING text is approximately 8 KB stored as a single `vector<u8>` constant in module bytecode. This contributes to one-time deploy gas and to the per-call gas of `read_warning()` (which copies the whole vector to the caller).
**Impact:** Negligible at current Sui gas prices. Worth being aware of: the bundle's own design philosophy ("on-chain WARNING ... full property + limitation list") trades package size for disclosure, and that's an explicit choice. Not a bug.
**Recommendation:** None. Documenting the trade-off so future maintainers know not to inline more text without weighing it.

## Math invariants reviewed

| Invariant | Status | Note |
|---|---|---|
| `TOTAL_SUPPLY = 10^18 < u64::MAX (≈1.84·10^19)` | verified | Fits with ample headroom |
| Fee tier amounts × 10^8 = nominal D values (1000, 100, 10, 1, 0.1 D) | verified | All five tiers cross-check against D's 8 decimals |
| `ICON_PREFIX_LEN (11) == len("data:image/")` | verified | Byte-counted: d-a-t-a-:-i-m-a-g-e-/ |
| `ICON_MIN_LEN (12) > ICON_PREFIX_LEN (11)` | verified | Forces ≥1 byte after prefix |
| Symbol byte range `[0x21, 0x7E]` | verified | Excludes space (0x20) and DEL (0x7F); matches WARNING #7 |
| `tokens_launched: u64` overflow | verified NA | At 1 launch/sec → ~5.8·10^11 yr to overflow |
| Symbol Table key = raw `vector<u8>` (no hash) | verified | Exact byte match, no collision surface |
| Atomicity of donate → table.add → metadata writes → mint → supply lock | verified | Sui tx atomicity covers all shared-object mutations on abort |
| `make_supply_burn_only` consumes TreasuryCap by value | verified | Enforced by Move type system; no second-mint path |
| `delete_metadata_cap` consumes MetadataCap by value | verified | No second-write path; framework `set_*` requires live cap |
| Pre-mint guard `coin::total_supply(&treasury) == 0` reflects all prior mints via this cap | verified | TreasuryCap is the unique mint authority for T |
| D's `donate_to_sp` `assert!(amt > 0)` reachable from factory? | verified NA | Smallest tier fee `FEE_5PLUS = 10_000_000 > 0`, plus exact-match check at factory L478 |

## Attack surface checked

| Vector | Result |
|---|---|
| Re-entry into `launch<T>` mid-flight via T's drop | no-exploit-found (T is phantom in caps; no T-typed value materialized inside launch) |
| Symbol squatting via cheap pre-claim | no-exploit-found (intentional design, FCFS, documented WARNING #2; tier-2 correction explicitly rejected) |
| Fee skim by factory holding `Balance<D>` | no-exploit-found (full Coin<D> moved into `donate_to_sp`; factory holds zero D balance at any point) |
| Pre-mint bypass (mint → launch → mint via same TreasuryCap) | no-exploit-found (`total_supply == 0` guard + by-value cap consumption in `make_supply_burn_only`) |
| UpgradeCap belonging to a different package than T's defining package | no-exploit-found in source (defended by L481–L483) **but untested per HIGH-1** |
| Sealing bypass via second OriginCap construction | no-exploit-found (init runs once at publish per Sui runtime; OriginCap struct construction is private to factory; only `#[test_only]` helper exposes it) |
| Re-launch after seal | no-exploit-found (`sealed` flag check at L446) |
| Numeric overflow in fee, supply, or counter | no-exploit-found (all values fit u64 with margin) |
| Cross-module ABI mismatch with `D::donate_to_sp` | no-exploit-found (signature matches verbatim D mainnet ABI quoted at bundle L161–L170; address resolved via `Published.toml` chain at build time) |
| `D::donate_to_sp` aborting mid-launch | no-exploit-found (smallest tier fee 0.1 D > 0; D's `assert!(amt > 0)` unreachable from factory; tx atomicity guarantees rollback if D ever changed — but D is sealed immutable) |
| Symbol Table corruption via raced submissions | no-exploit-found (Sui sequencer serializes shared-object mutations; first writer wins, second aborts `E_SYMBOL_TAKEN`) |
| Metadata mutation post-launch via second MetadataCap | no-exploit-found (`MetadataCap` construction is one-shot per OTW init; framework-enforced) |
| Forging a fake `UpgradeCap` | no-exploit-found (`UpgradeCap` construction is private to `sui::package`; only created by the publish/upgrade flow) |
| Type confusion `Coin<PEPE>` vs `Coin<DOGE>` | no-exploit-found (Move generics are nominal; T is enforced compile-time via type unification across `Currency<T>`, `TreasuryCap<T>`, `MetadataCap<T>`) |
| Replay of `launch<T>` for same T post-success | no-exploit-found (TreasuryCap consumed by `make_supply_burn_only`; second call has no cap to supply; symbol also locked in factory namespace) |
| Hash-collision DoS on symbol Table | no-exploit-found (`Table<vector<u8>, _>` keys by raw bytes, not hash; collision impossible by construction) |
| Wrong-package UpgradeCap supplied to `seal()` | **partial gap**: `seal()` does not validate `upgrade.package == this_factory_pkg`; if deployer wallet is compromised, attacker could call seal with a UpgradeCap for a different package they control, sealing that package and leaving factory pkg upgradeable. See MEDIUM-1 recommendation. |

## Final recommendation

**Block on:**
1. **HIGH-1** — re-submit the bundle with tests that compile against the source. Add positive coverage (publish OTW, capture cap, launch with it, assert immutability) and negative coverage (mismatched cap, expect `E_UPGRADE_CAP_MISMATCH`). This is the single hard blocker.
2. **MEDIUM-1** — add at least one test that exercises the real `factory::seal()` with a real `UpgradeCap` (not the `test_only` bypass). Optionally add cap-package validation to `seal()` mirroring `launch()`.

**Recommended before sealing the factory:**
3. **MEDIUM-2** — reconcile the bundle's self-reported numbers; regenerate from a single source of truth with commit hashes stamped.
4. **LOW-2** — paste the relevant `std::type_name` snippet (or a `disassemble | grep` excerpt) into the bundle so the `defining_id<T>()` call is independently verifiable, mirroring the verifiable-claims pattern already used for D.

**Optional / design-call (the user has previously declined similar refinements, current state is workable, but each warrants a one-line acknowledgement in either WARNING text or the deploy runbook):**
5. **LOW-1** — document the "no upgrade between publish and launch" constraint.
6. **LOW-3** — `try_utf8` early-validation, or note frontend pre-validation responsibility.
7. **INFO-1** — deploy runbook should require seal-in-same-wallet-session, OR add `transfer_origin_cap`.
8. **INFO-2** — extend WARNING #4 with one sentence about SVG inline-render behavior, OR reject SVG at factory layer.

**Re-audit scope after fix:** narrow.
- Confirm the corrected test file builds and `sui move test` actually passes 30+ cases including the new UpgradeCap coverage and the new real-`seal` coverage.
- Re-verify `seal()` body against the new sealing test.
- No re-review of source line-by-line is needed for the items above; the source as written is consistent with the design intent on every code path I traced. The `launch<T>` flow (assertions → `make_immutable(upgrade_cap)` → `donate_to_sp(fee)` → `table.add(symbol)` → metadata writes → `delete_metadata_cap` → mint → transfer → `make_supply_burn_only`) is correctly atomic; `init` correctly mints OriginCap once and shares FactoryRegistry; `fee_for_symbol_len` matches the WARNING tier table.

If HIGH-1 is fixed by replacing the test file with the correct version (i.e., the source was always correct and only the tests pasted into the bundle were stale), the verdict moves from YELLOW to GREEN with the LOW/INFO items as non-blocking polish.

---

*Auditor note: I did not run `sui move build` or `sui move test` against the bundle (no Sui toolchain available in the audit environment). All findings are from line-by-line static review of the bundle artifacts. HIGH-1 was discovered by direct arity comparison between `sources/factory.move` L433–L445 (11 parameters) and `tests/factory_tests.move` call sites (10 arguments at every site); it does not require toolchain execution to confirm. All other findings derive from reading the source against the framework primitives' documented semantics in the version pinned at `6d4ec0b0…`.*
