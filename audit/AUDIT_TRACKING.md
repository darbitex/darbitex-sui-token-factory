# R1 + R2 External Audit — Tracking

R1 Bundle: `AUDIT_R1_BUNDLE.md` (1554 LOC)
R2 Bundle: `AUDIT_R2_BUNDLE.md` (660 LOC, post-F-14, post-testnet)
Source under audit: `darbitex_sui_token_factory::factory` v0.1.0, **286 LOC** (post-R2)
Self-audits: `SELF_AUDIT_R1.md` + `SELF_AUDIT_R2.md` (post-F-14 case study)

## R2 round (post-F-14 fix + testnet validation, 2/6 received)

| Auditor | File | Verdict | HIGH | MED | LOW | INFO | Status |
|---|---|---|---|---|---|---|---|
| Qwen | `EXTERNAL_R2_QWEN.md` | **GREEN** | 0 | 0 | 0 | 0 | ✅ received — **R1 HIGH-1 + MED-1 RETRACTED** |
| Claude-R2 | `EXTERNAL_R2_CLAUDE.md` | **GREEN** | 0 | 0 | 0 | 2 | ✅ received — R1 YELLOW resolved |
| Gemini | `EXTERNAL_R2_GEMINI.md` | — | — | — | — | — | ⏳ pending |
| DeepSeek | `EXTERNAL_R2_DEEPSEEK.md` | — | — | — | — | — | ⏳ pending |
| Kimi | `EXTERNAL_R2_KIMI.md` | — | — | — | — | — | ⏳ pending |
| Grok | `EXTERNAL_R2_GROK.md` | — | — | — | — | — | ⏳ pending |

**Claude-R2 R2 highlights:**
- F-14 fix verified sound (`defining_id<OriginCap>()` correct runtime self-reference)
- Independently grep-checked all source for sibling `@addr` literal bugs → none found
- Confirmed all R1 carryover items (F-9, F-11, F-13, atomicity, threat model) intact
- R1 YELLOW (bundle staleness) resolved post-bundle-regen
- 2 INFO observations:
  - INFO-1: Doc improvement — add note to DEPLOY_RUNBOOK.md re: testnet rehearsal mandatory for any "runtime cap field vs package self-reference" assertion. Lesson learned from F-14.
  - INFO-2: Note seal binding shares "no upgrade between publish and use" property with F-11. Already covered by WARNING point 10 implicitly; could be explicit.
- Pre-mainnet checklist: disassemble mainnet bytecode + grep for residual `0x0` operand in seal body (extra rigor for sealed-immutable contract).

**Notable Qwen R2 admission:** Qwen explicitly retracted both R1 disputed findings:
> "I concur with the R2 bundle's correction. Sui's shared-object execution model serializes conflicting transactions at consensus, and the VM guarantees full state rollback on abort. The previously flagged race condition (HIGH-1) and post-donation UTF-8 risk (MEDIUM-1) are confirmed false positives/resolved under Sui's execution semantics. R1 verdict converges to GREEN."

This validates the original submitter analysis (Qwen R1 was based on EVM-style mental model, not Sui semantics).

## R1 round (closed, 6/6 received)

## Auditor responses

| Auditor | File | Verdict | HIGH | MED | LOW | INFO | Status |
|---|---|---|---|---|---|---|---|
| Grok | `EXTERNAL_R1_GROK.md` | **GREEN** | 0 | 0 | 0 | 4 | ✅ received |
| DeepSeek | `EXTERNAL_R1_DEEPSEEK.md` | **GREEN** | 0 | 0 | 1 | 2 | ✅ received |
| Qwen | `EXTERNAL_R1_QWEN.md` | **YELLOW** | 1 ⚠️ | 1 ⚠️ | 2 | 2 | ✅ received (HIGH + MED DISPUTED) |
| Gemini | `EXTERNAL_R1_GEMINI.md` | **GREEN** | 0 | 0 | 0 | 1 | ✅ received |
| Kimi | `EXTERNAL_R1_KIMI.md` | **GREEN** | 0 | 0 | 1 | 2 | ✅ received |
| Claude-R2 | `EXTERNAL_R1_CLAUDE.md` | **YELLOW** | 1 | 2 | 3 | 3 | ✅ received (HIGH about bundle integrity, not contract) |

## Aggregate scoreboard (FINAL, 6/6 received)

- **HIGH findings:** 2 total
  - Qwen HIGH-1 (symbol race TOCTOU) — **DISPUTED** as false-positive; contradicted by Gemini + Kimi explicit atomicity claims and verified by submitter analysis (see "Disputed findings"). NO contract bug.
  - Claude-R2 HIGH-1 (bundle inline test source omits `user_upgrade_cap` arg, doesn't match live source signature) — **VALID bundle integrity issue, NOT contract bug.** Live tree tests pass 32/32 with mint_user_upgrade_cap injection; bundle inline test source is stale (was not re-synced after F-9/F-11 patches landed in live tree).
- **MEDIUM findings:** 3 total
  - Qwen MED-1 (UTF-8 abort post-donation) — **DISPUTED** false-positive. Atomicity covers this.
  - Claude-R2 MED-1 (no test exercises real `seal()` path) — **VALID test coverage gap.** Tests use `test_seal_without_upgrade_cap` helper which bypasses real `make_immutable`. Real `seal()` path untested.
  - Claude-R2 MED-2 (bundle self-reporting inconsistency: 30 vs 31 cases, conflicting self-audit counts) — **VALID bundle metadata issue.**
- **LOW findings:** 7 total (DeepSeek LOW-1 + Qwen LOW-1, LOW-2 + Kimi LOW-1 + Claude-R2 LOW-1, LOW-2, LOW-3)
- **INFO observations:** 14 total

## Convergent themes across auditors (running)

### Theme A — UTF-8 / validation ordering (3 auditors converging)
- DeepSeek INFO-1: acknowledges atomic revert is correct, no action.
- Qwen MED-1: claims fund-loss (DISPUTED — atomicity covers this).
- Kimi LOW-1: notes ordering "violates defensive pattern" but explicitly confirms atomicity prevents fund loss; recommends move `string::utf8` calls earlier for UX/debuggability.
- Pattern: 3 auditors flag the SAME ordering observation, with Kimi's framing (UX, not security) being the most accurate. Worth discussing as a Tier-2 polish in consolidation.

### Theme B — Atomicity guarantees confirmed independently
- Gemini explicitly: "Sui VM's native transaction atomicity ensures that if any string validation, capability consumption, or duplication assertion (`E_SYMBOL_TAKEN`) fails, the consumed `Coin<D>` fee is atomically rolled back."
- Kimi explicitly: "Sui tx atomicity ensures abort at any step reverts `donate_to_sp` and `make_immutable`."
- These directly contradict Qwen HIGH-1's reproduction model.

### Theme C — Pre-seal upgrade window (1 auditor)
- Kimi INFO-1: deployer holds factory's UpgradeCap between `init` and `seal`; theoretical pre-seal upgrade vector. Mitigation: WARNING + verify `is_sealed()` before launch. Noted; no action needed beyond existing disclosure.

### Theme D — `seal()` UpgradeCap not validated for factory-self (1 auditor)
- DeepSeek INFO-2: mirrors F-11 pattern. Recommends adding similar bind for factory's own seal. Defense-in-depth.

## Findings catalog (no apply yet — discussion phase after all 6 in)

### Disputed findings (cross-auditor reconciliation)

| Finding | Auditor | Severity | Cross-auditor verdict |
|---|---|---|---|
| HIGH-1 | Qwen | HIGH (race condition) | **CONTRADICTED by Gemini + Kimi.** Both Gemini and Kimi explicitly state Sui's tx atomicity reverts `donate_to_sp` if any later step (including `E_SYMBOL_TAKEN` and `table::add`) aborts. Qwen's reproduction model implies partial-commit / interleaved shared-object writes, which Sui does not permit. Qwen's recommendation (reorder `table::add` before `donate_to_sp`) is harmless if applied but does not fix any actual bug; the atomicity argument is what protects funds. **Submitter recommendation: classify as FALSE POSITIVE pending Claude-R2 round.** No code change indicated by 4/5 auditors. |
| MED-1 | Qwen | MEDIUM (UTF-8 abort post-donation) | **CONTRADICTED by Gemini's atomicity claim.** Same logic. **However, this overlaps with Theme A (validation ordering)** — DeepSeek + Kimi both note the same ordering observation but classify correctly as INFO/LOW (UX/debuggability, not fund-loss). Submitter recommendation: classify as DISPUTED-but-overlap-with-Theme-A; consider Theme A polish in consolidation. |

### LOW findings

| Finding | Auditor | Where | Summary |
|---|---|---|---|
| LOW-1 | DeepSeek | `WARNING` constant | WARNING doesn't explicitly state pre-mint check happens BEFORE fee donation (post-F-1 reorder). Documentation only. |
| LOW-1 | Qwen | `table::add` error code | No custom error for unexpected framework-level table::add failure. Operational friction only, no security impact. |
| LOW-2 | Qwen | WARNING size ~2KB | Marginal deployment gas cost (~0.001 SUI). No security impact. Intentional design tradeoff. |
| LOW-1 | Kimi | UTF-8 ordering | Move `string::utf8` calls earlier in `launch` for UX/debuggability; explicitly notes Sui atomicity covers fund safety. Polish, not security. |

### INFO findings

| Finding | Auditor | Where | Summary |
|---|---|---|---|
| INFO-1 | Grok | launch ordering | Misread — claims pre-mint check is after `make_immutable`/`donate_to_sp`. Actual code: pre-mint at line 174, BEFORE both. |
| INFO-2 | Grok | symbol Table | Symbol namespace is factory-local (already documented in WARNING). |
| INFO-3 | Grok | icon prefix | Confirms correct behavior. |
| INFO-4 | Grok | lint suppression | Standard pattern acknowledged. |
| INFO-1 | DeepSeek | string::utf8 abort | Acknowledges intended atomic revert. |
| INFO-2 | DeepSeek | `seal()` UpgradeCap not validated | Recommends `assert!(package::upgrade_package(&upgrade) == @darbitex_sui_token_factory, E_BAD_UPGRADE_CAP)` for defense-in-depth, mirroring F-11's pattern for launch's user_upgrade_cap. Defense-in-depth, not a security requirement. |
| INFO-1 | Qwen | self-audit missed race | Process observation that internal self-audit didn't catch the race condition Qwen claims. (Conditional on HIGH-1 being valid; if HIGH-1 is false positive, this INFO is moot.) |
| INFO-2 | Qwen | exact-fee UX | Frontend wizard responsibility note. No code change. |
| INFO-1 | Gemini | UpgradeCap + upgrade-before-launch | Recognizes our F-11 fix; confirms upgrade-before-launch abort is "highly desirable fail-safe enforcing tokens launched on fresh untampered v1 package." Documentation-only recommendation for frontend wizard. Already noted in self-audit F-11 edge case. |
| INFO-1 | Kimi | pre-seal upgrade window | Deployer holds factory's UpgradeCap between init and seal; users should verify `is_sealed()` before launch. Documented in WARNING + cover letter. |
| INFO-2 | Kimi | UTF-8 abort code source | Framework abort code instead of factory-specific. Marginal dev-experience improvement, no security. |

## Cross-auditor patterns (to watch)

- **Pre-mint ordering** — Grok flagged as INFO (misread), DeepSeek flagged as LOW (stale WARNING). Both surface around the same area but distinct concerns.
- **`seal()` cap validation** — DeepSeek INFO-2 raises a NEW concern not in self-audit: factory's own `seal()` doesn't validate UpgradeCap. Symmetric to F-11 (which fixed the same issue in launch). Worth flagging for discussion.

## Decision rule for incoming findings

Per `feedback_auditor_rec_signoff.md`:
- HIGH safety bug → discuss + likely apply, re-audit
- MEDIUM safety bug → discuss + apply, re-audit
- LOW / INFO → log only; **NO auto-apply**; consolidation phase after all 6 auditors return

**SOP per user (2026-04-29):** No code/doc changes during incoming audit phase. Save responses verbatim, update tracking, defer all action items to consolidation discussion after final auditor lands.

## Status (FINAL R1)

- ✅ Self-audit GREEN
- ✅ Grok external GREEN (0/0/0/4)
- ✅ DeepSeek external GREEN (0/0/1/2)
- ⚠️ Qwen external YELLOW (1 DISPUTED HIGH + 1 DISPUTED MED + 2 LOW + 2 INFO)
- ✅ Gemini external GREEN (0/0/0/1)
- ✅ Kimi external GREEN (0/0/1/2)
- ⚠️ Claude-R2 external YELLOW (1 VALID bundle-integrity HIGH + 2 VALID MED + 3 LOW + 3 INFO)

**Final aggregate (6/6):** 4 GREEN + 2 YELLOW.
- Contract source: 0 HIGH/MED bugs across all 6 auditors (Qwen's claims overruled).
- Bundle/test: 1 HIGH bundle staleness (Claude-R2) + 1 MED test gap (Claude-R2) + 1 MED bundle metadata (Claude-R2). All fixable without contract code change.

## Consolidation summary (for discussion, NOT auto-applied)

### Items requiring contract source change: NONE.
The contract source as it sits in the live tree is GREEN by all 6 auditors (Qwen's HIGH-1 is rebutted by 5/5 other auditors).

### Items requiring TEST changes (proposed, awaits user sign-off):
1. **Add positive UpgradeCap consumption test** (Claude-R2 HIGH-1): publish a test OTW package via test_scenario, capture real UpgradeCap, run launch, assert the resulting package is immutable. (Already partially covered: `test_launch_wrong_upgrade_cap_aborts` is the negative test.)
2. **Add real `seal()` path test** (Claude-R2 MED-1): currently tests use `test_seal_without_upgrade_cap` which bypasses `make_immutable`. Add a test that captures the factory's UpgradeCap (via `package::test_publish` helper) and calls real `seal()`.

### Items requiring SOURCE-but-not-launch change (proposed, awaits user sign-off):
3. **Add `cap_pkg == this_factory_pkg` validation in `seal()`** (DeepSeek INFO-2 + Claude-R2 MED-1 second part): mirror F-11 pattern for factory's own seal. Defense-in-depth.
4. **Move `string::utf8` calls earlier in launch + use `try_utf8` with factory error codes** (DeepSeek INFO-1, Qwen MED-1, Kimi LOW-1, Claude-R2 LOW-3 — Theme A, 4 auditors converging): not security but UX/debuggability. Suggested ~6 LOC + 3 new error codes.

### Items requiring BUNDLE/DOC change only (proposed, awaits user sign-off):
5. **Re-sync bundle's inline test source** (Claude-R2 HIGH-1): pull from live tree, ensure all `factory::launch<T>(...)` call sites in inline test source include `mint_user_upgrade_cap<T>(ts::ctx(&mut sc))` arg. Also fix bundle cover letter "31 cases" claim, update build output to "32/32".
6. **Reconcile self-audit count discrepancies** (Claude-R2 MED-2): bundle says "0 HIGH / 1 MED resolved / 5 LOW resolved" in cover letter and "0 HIGH / 0 MED / 4 LOW" in build status. Pick canonical numbers.
7. **Add `std::type_name::defining_id` snippet to bundle reference section** (Claude-R2 LOW-2): close the verifiable-claims loop, similar to D's `donate_to_sp` quote.
8. **Update WARNING text re pre-mint check ordering** (DeepSeek LOW-1): explicitly state pre-mint check happens BEFORE fee donation.
9. **Document upgrade-before-launch constraint** (Gemini INFO-1, Claude-R2 LOW-1): add to WARNING that user must launch on fresh, un-upgraded OTW package.
10. **Document SVG icon execution risk** (Claude-R2 INFO-2): WARNING #4 should note that `data:image/svg+xml` may execute script in some wallets.

### Items requiring DEPLOY RUNBOOK change (proposed, awaits user sign-off):
11. **Mandate seal-in-same-wallet-session as deploy** (Claude-R2 INFO-1): OriginCap is non-transferable, so seal must occur from deployer wallet before key rotation.

### Items dismissed (no action proposed):
- Qwen HIGH-1 (race condition) — false positive; contract atomicity is sound.
- Qwen MED-1 (UTF-8 atomicity) — false positive; tx-level atomicity covers it. Theme A (item #4) is the legitimate framing.
- Qwen LOW-1 (table::add error code) — framework-level, not actionable.
- Qwen LOW-2 (WARNING size) — intentional design tradeoff.
- Grok INFO-1 (misread on pre-mint order) — already correctly ordered in source.
- Grok INFO-2 (symbol namespace local) — already in WARNING.
- Grok INFO-3 (icon prefix) — confirms correct.
- Grok INFO-4 (lint suppression) — standard.
- DeepSeek INFO-1 (UTF-8 abort) — overlaps with Theme A item #4.
- Kimi INFO-2 (UTF-8 abort code source) — overlaps with Theme A item #4.
- Claude-R2 INFO-3 (WARNING ~8KB) — intentional design tradeoff, no action.

## Decision gate

**Status:** awaiting user discussion on items 1-11 above. Per user SOP (2026-04-29), no code/doc/bundle changes applied without sign-off.

**Suggested order of discussion:** 1+2 (test additions, low risk, high value) → 3 (seal hardening, mirror existing F-11 pattern) → 4 (Theme A polish) → 5+6+7+8+9+10 (doc/bundle hygiene) → 11 (runbook).

If 1+2+3 are approved and applied, recommend re-issuing bundle for narrow re-audit (Claude-R2 self-stated re-audit scope: "narrow"). If only doc/bundle items applied, no re-audit needed.
