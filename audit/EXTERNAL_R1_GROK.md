# External R1 Audit Response — Grok

**Auditor:** Grok
**Date:** 2026-04-29
**Bundle reviewed:** `AUDIT_R1_BUNDLE.md` (1554 LOC, includes F-1/F-2/F-3/F-4/F-9/F-10/F-11 patches)

---

## Executive summary

**Verdict: GREEN** — The factory is a clean, permissionless, highly defensive coin launcher with strong atomicity guarantees and no material fund-loss, supply-inflation, or immutability bypass paths identified. All high-priority audit goals (fund safety, pre-mint guard, metadata/supply locks, symbol uniqueness, cross-module ABI match, UpgradeCap binding, sealing irreversibility) hold under Sui's transaction atomicity and Move type system. Minor documentation/edge-case observations exist, but nothing blocks deployment or sealing. The design philosophy of "zero rugpull surface" and "4-dimension atomic lock at launch" is correctly implemented.

## Findings

No **HIGH** findings.

No **MEDIUM** findings.

No **LOW** findings requiring code changes.

### INFO-1: `launch<T>` order of operations puts expensive side-effects early in some failure paths

**Where:** `sources/factory.move:172–189` (fee check + pre-mint check before `donate_to_sp`, but `make_immutable` is before donation)

**Issue:** `package::make_immutable(user_upgrade_cap)` and `D::D::donate_to_sp` (which joins to the shared `sp_pool` and emits an event) occur before the final pre-mint guard (`total_supply == 0`). Most validation is upfront, but in the narrow window where a caller passes a pre-minted TreasuryCap, the UpgradeCap is already consumed and the fee is donated before the abort on `E_PREMINTED`.

**Impact:** No fund loss to the caller (fee is intentionally paid and donated; abort still rolls back the `sp_pool` join and event because of full tx atomicity). However, the caller's OTW package becomes immutable even on a failed launch due to pre-mint. This is a mild footgun if the user submits a malformed Tx3 with a pre-minted TreasuryCap (e.g., testing mistake or copy-paste error).

**Reproduction:** Pass a TreasuryCap that already has supply > 0 (see existing `test_launch_preminted` which expects the abort).

**Recommendation:** Consider moving the pre-mint guard (`assert!(coin::total_supply(&treasury) == 0, E_PREMINTED);`) to the very top of mutable operations (right after the sealed check and before `make_immutable`). This is a pure readability / UX improvement; not a security issue due to atomicity. The current order is already much improved from the self-audit note.

### INFO-2: Symbol namespace is factory-local only (intentional, but worth explicit frontend note)

**Where:** `symbols: Table<vector<u8>, TypeName>`, `symbol_taken`, and `E_SYMBOL_TAKEN` check.

**Issue:** The uniqueness guard only prevents duplicate symbols *within tokens launched through this specific factory*. It does not (and cannot) prevent the same symbol bytes from being used in a raw `new_currency_with_otw` publish or in another factory. Sui's `coin_registry` itself does not enforce global symbol uniqueness.

**Impact:** None at the contract level (this matches the documented design and the WARNING text). Legitimate users could still face "symbol collision" UX confusion if a squatter publishes the same ticker outside the factory.

**Recommendation:** No code change needed. The existing `read_warning()` and frontend pre-check recommendation (`symbol_taken` view) already cover this. Consider adding a short note in the WARNING or docs that "factory namespace protection is best-effort within this launcher."

### INFO-3: Icon prefix check is strict byte-wise and case-sensitive (correct but narrow)

**Where:** Lines 156–165: exact `b"data:image/"` prefix check (11 bytes).

**Issue:** The check correctly rejects `https://` and `ipfs://` as intended. It also rejects variants like `DATA:IMAGE/` (uppercase) or `data:image/png` without the trailing `/` wait—no, the prefix includes the `/` after `image`. The provided `valid_icon()` test uses `data:image/png;...` which matches.

**Impact:** None — this is by design to enforce on-chain immutable `data:` URIs. Malformed or non-`data:image/` schemes are correctly rejected.

**Recommendation:** None. The boundary tests (`too_short`, `https_reject`, `ipfs_reject`) provide good coverage. If the design ever wants to allow `data:image/svg+xml;base64,...` etc., the prefix is already permissive enough after the `image/`.

### INFO-4: Minor test-only surface and lint suppression

**Where:** `#[allow(lint(self_transfer))]` on `launch`, test-only helpers (`init_for_testing`, `test_seal_without_upgrade_cap`, OTW test modules).

**Issue:** Standard for factories that self-transfer the minted supply to the caller. The test-only seal bypass is isolated and does not affect mainnet paths.

**Impact:** None.

**Recommendation:** None required. Documentation in the cover letter already notes the intentional lint suppression.

## Math invariants reviewed

- **Pre-mint guard + fixed supply**: `total_supply(&treasury) == 0` at entry + `mint(..., TOTAL_SUPPLY, ...)` + `make_supply_burn_only` (consumes TreasuryCap) → exactly 1B × 10^9 units minted to caller, no further minting possible. **Verified** (framework + tests confirm `BurnOnly` state prevents mint).
- **Fee exact match**: `coin::value(&fee) == tier_fee` (no under/overpay). Fee fully consumed into `D::sp_pool`. **Verified** (atomic + D's `donate_to_sp` matches provided ABI exactly; `amt > 0` is defense-in-depth).
- **Symbol length/byte range**: 1–32 bytes, each byte ∈ [0x21, 0x7E]. **Verified** via loop + existing tests (boundaries at `!` and `~`, space rejection).
- **Name/desc/icon length + icon prefix**: Enforced before any mutation. **Verified**.
- **tokens_launched counter**: Simple `u64` increment, no overflow risk in practice. **Verified**.
- **No partial fee leak / split**: Full `Coin<D>` passed through; factory never holds balance. **Verified**.

## Attack surface checked

- **Fund-loss path**: No-exploit-found. All failure paths revert fully; fee only moves on successful path.
- **Symbol squatting / DoS / permanent lock**: No-exploit-found. Table key is exact `vector<u8>`; abandoned txs do not claim symbols due to atomicity. Race condition resolved FCFS by mempool.
- **Pre-mint guard correctness / re-mint**: No-exploit-found. TreasuryCap consumed by-value in `make_supply_burn_only`. **Verified**.
- **Metadata immutability**: No-exploit-found. `delete_metadata_cap` + no second cap creation path makes `set_*` impossible afterward. **Verified**.
- **Supply state lock (BurnOnly)**: No-exploit-found. **Verified**.
- **Fee accounting to D sp_pool**: No-exploit-found. Exact ABI match.
- **Cross-module ABI mismatch**: No issue.
- **Re-entry / callback / generic T abuse**: No-exploit-found. No materialized values of phantom `T` inside `launch`.
- **Atomicity / partial commit**: No-exploit-found.
- **Sealing irreversibility / OriginCap bypass**: No-exploit-found.
- **UpgradeCap mismatch / cross-package**: The check `package::upgrade_package(&user_upgrade_cap) == object::id_from_address(type_name::defining_id<T>())` correctly enforces the cap belongs to the OTW package containing `T`. No obvious escape (type safety prevents punning). **Verified**.
- **Caller's UpgradeCap consumption**: Always consumed on the successful path. Type system prevents dropping it. No bypass path identified.
- **Malicious T abilities / witness**: No leverage; `T` is phantom in all used types.

## Final recommendation

**Ship-ready.** No blockers. The contract is ready for mainnet deployment and subsequent `package::make_immutable` sealing of the factory itself. All critical invariants and the 4-dimension atomic lock (supply + metadata + factory namespace + caller's OTW package) hold.

Consider applying **INFO-1** (reorder pre-mint check earlier) as a small polish before final publish for better UX on malformed launches. The on-chain `read_warning()` already provides excellent transparency.

The produced tokens inherit strong guarantees from Sui framework primitives + factory locks, matching or exceeding the referenced Aptos Token Factory v1 profile in immutability and permissionlessness.

Good work on the defensive design, comprehensive tests (30+ cases covering all branches), and self-audit. No re-audit needed unless significant changes are made.

---

## Submitter response

| Finding | Verdict | Action |
|---|---|---|
| INFO-1 | **already addressed** in current source | Pre-mint check (`assert!(coin::total_supply == 0, E_PREMINTED)`) is at line 174 — BEFORE `make_immutable` at line 179 AND `donate_to_sp` at line 181. Grok's prose appears to misread the source order or refer to pre-F-1 commit. The recommendation Grok proposes is exactly what is currently implemented. No action needed. |
| INFO-2 | already documented | WARNING constant (`read_warning()`) point (2) explicitly states: "Symbol uniqueness is enforced within this factory's namespace only. The same byte-symbol may exist in raw new_currency_with_otw publishes outside this factory or in other Sui factories. Frontend wizards should pre-check symbol_taken before user spends Tx1 gas." Sufficient on-chain disclosure. No action needed. |
| INFO-3 | no recommendation | Confirms correct behavior. No action needed. |
| INFO-4 | no recommendation | Standard pattern acknowledged. No action needed. |

**Net new actions from Grok R1:** 0 code changes. 0 doc changes. 0 test additions.

**Status:** Grok GREEN, ship-ready per Grok. Awaiting 5 more LLM rounds (Gemini / DeepSeek / Qwen / Kimi / Claude-R2) before declaring R1 audit complete.
