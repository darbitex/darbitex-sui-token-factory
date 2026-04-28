# Darbitex Sui Token Factory — Self-Audit R1

**Package:** `darbitex_sui_token_factory` v0.1.0
**Source:** `sources/factory.move` (245 LOC)
**Tests:** `tests/factory_tests.move` + `factory_pepe.move` + `factory_doge.move` (27 tests, all green)
**Date:** 2026-04-28
**Dependencies:** `Sui` rev `6d4ec0b0`, `D` local `../d/sui` (pinned to mainnet pkg `0x898d83f0…`)
**Auditor:** Claude (self-audit, pre-external-LLM-rounds)

## Scope

Single-module satellite that registers fixed-supply 1B-9-decimal coins on Sui via permissionless `launch<T>` entry. Routes fee D coins through `D::D::donate_to_sp` as agnostic SP donation. Self-burn inherited from `coin_registry::burn` post `make_supply_burn_only`.

External integration points: `sui::coin_registry`, `sui::coin`, `sui::package`, `sui::table`, `sui::event`, `sui::transfer`, `D::D::donate_to_sp`.

---

## 1. ABI surface

Public entries:
| Function | Inputs | Outputs | Mutates |
|---|---|---|---|
| `launch<T>` | `&mut FactoryRegistry`, `&mut Currency<T>`, `TreasuryCap<T>`, `MetadataCap<T>`, `vector<u8>×3`, `Coin<DCoin>`, `&mut DRegistry`, `&mut TxContext` | none | factory + currency + d_reg, sender wallet (mint receipt) |
| `seal` | `OriginCap`, `&mut FactoryRegistry`, `UpgradeCap`, `&mut TxContext` | none | factory.sealed, package immutability |

Public views (read-only):
| View | Returns |
|---|---|
| `is_sealed(&FactoryRegistry)` | `bool` |
| `tokens_launched(&FactoryRegistry)` | `u64` |
| `symbol_taken(&FactoryRegistry, vector<u8>)` | `bool` |
| `symbol_owner(&FactoryRegistry, vector<u8>)` | `TypeName` (aborts if absent) |
| `fee_for_symbol(vector<u8>)` | `u64` |

Test-only (`#[test_only]`):
- `init_for_testing`, `test_mint_origin_cap`, `test_seal_without_upgrade_cap`

Private helpers: `init`, `fee_for_symbol_len`.

**Verdict:** ✅ Surface is minimal and matches design spec. No admin functions, no fee withdraw, no metadata mutator post-launch, no supply-cap re-issuance. Permissionless top to bottom.

---

## 2. Args validation

Per-arg cross-check against spec:

| Arg | Source | Validation in `launch` | Notes |
|---|---|---|---|
| `factory_reg` | shared object | `!sealed` gate | shared mutability ok |
| `currency` | shared via `finalize_registration` | `decimals==9` + symbol read/validate | OTW-bound, exists once per T |
| `treasury` | wallet (created in user OTW init) | `total_supply==0` | consumed by `make_supply_burn_only` |
| `metadata_cap` | wallet (from `finalize`, NOT `finalize_and_delete_metadata_cap`) | type-bound to T | consumed by `delete_metadata_cap` |
| `name` | bytes input | `1 ≤ len ≤ 64` + UTF-8 valid (via `string::utf8`) | factory writes |
| `description` | bytes input | `1 ≤ len ≤ 1000` + UTF-8 valid | factory writes |
| `icon_url` | bytes input | `12 ≤ len ≤ 65_536` + prefix `data:image/` + UTF-8 valid | factory writes |
| `fee` | wallet `Coin<DCoin>` | `value == tier_fee` (exact, no overpay/underpay) | consumed by `donate_to_sp` |
| `d_reg` | shared D::Registry | none — passed through | mutated by `donate_to_sp` |

**Verdict:** ✅ Every arg has a check or is consumed via type-safe pattern. No unchecked input reaches a state mutation.

---

## 3. Math

- `fee_for_symbol_len(len: u64) -> u64`: branch table over `len ∈ {1,2,3,4,>=5}`. Returns hardcoded constants. No arithmetic, no overflow. ✅
- `tokens_launched + 1`: u64 increment. Saturation at u64::MAX = 1.84e19. At 1 launch/sec, overflow in 584 billion years. Not a concern. ✅
- `TOTAL_SUPPLY = 10^18`: fits in u64::MAX (1.84e19). ✅
- Symbol byte loop: `i < sym_len`, bounded by `SYMBOL_MAX_LEN=32`. Each iteration: 1 borrow + 2 comparisons. No arithmetic risk. ✅
- Icon prefix loop: `j < 11`. Constant-bounded. ✅
- `coin::total_supply(&treasury)`: returns `u64` from `Supply<T>` counter. Compared `==0`. No arithmetic. ✅
- `coin::mint(&mut treasury, TOTAL_SUPPLY, ctx)`: framework-handled supply increment. Already verified `total_supply==0`, so post-mint = `TOTAL_SUPPLY` exactly. No overflow. ✅

**Verdict:** ✅ No mathematical operations beyond u64 increment + constant comparison. Zero overflow surface.

---

## 4. Reentrancy

Single-call atomic flow. Re-entry vectors checked:

| Vector | Path | Verdict |
|---|---|---|
| Callback via `Coin<DCoin>` drop | `Coin` has only `key, store` (no `drop`). Must be explicitly consumed. | ✅ no callback |
| Callback via `T`'s drop impl | `T` is phantom in `Currency<T>`/`TreasuryCap<T>`/`MetadataCap<T>`. No T-typed value materialized inside `launch`. | ✅ no callback |
| Re-entry via `D::donate_to_sp` | Implementation = `balance::join` + `event::emit`. No external module calls. | ✅ leaf call |
| Re-entry via `coin_registry::set_*` | Implementation = direct field assignment (`currency.name = name`). No callbacks. | ✅ leaf calls |
| Re-entry via `coin_registry::make_supply_burn_only` | Implementation = supply state swap. No callbacks. | ✅ leaf call |
| Re-entry via `coin::mint` | Increments supply counter, allocates `Coin<T>`. No callbacks. | ✅ leaf call |
| Cross-tx re-entry | Sui sequentializes shared-object writes. Concurrent `launch` calls against same factory serialize. | ✅ deterministic |

**Verdict:** ✅ Zero reentrancy surface. All callees are leaf operations on the framework or pure state.

---

## 5. Edges

Boundary conditions checked against caps:

| Field | Min | Max | Test coverage |
|---|---|---|---|
| symbol len | 1 | 32 | `_symbol_too_long` (33) ✅; **gap: empty symbol (len=0) untested** ⚠️ |
| symbol byte | 0x21 | 0x7e | `_symbol_with_space` (0x20) ✅; **gap: 0x7f DEL untested** ⚠️ |
| name len | 1 | 64 | `_name_empty` (0) ✅, `_name_65_bytes` ✅ |
| desc len | 1 | 1000 | `_desc_empty` (0) ✅, `_desc_too_long` (1001) ✅ |
| icon len | 12 | 65_536 | `_icon_too_short` (11) ✅, `_icon_too_long` (65_537) ✅ |
| icon prefix | `data:image/` | — | `_icon_https_reject`, `_icon_ipfs_reject` ✅ |
| fee | exact tier | exact tier | `_fee_short` (-1) ✅, `_fee_overpay` (+1) ✅ |
| decimals | 9 | 9 | `_decimals_8_reject` ✅ |
| sealed | false → true | irreversible | `_seal_flips_state`, `_seal_twice_aborts`, `_after_seal_aborts` ✅ |
| pre-mint supply | 0 | 0 | `_preminted` (mint(1) before launch) ✅ |

**Verdict:** ✅ Most cap edges tested. Two minor coverage gaps (symbol len=0, symbol byte=0x7f) — defense in depth, not exploitable. Recommended to add for completeness.

---

## 6. Interactions

Cross-module call ordering and dependencies:

```
launch<T> body, in execution order:
  L133  assert !factory_reg.sealed                          [self read]
  L135  coin_registry::decimals(currency)                   [framework read]
  L137  coin_registry::symbol(currency)                     [framework read, returns String]
  L138  string::into_bytes(sym_str)                         [stdlib]
  L142  vector::borrow + range check (loop)                 [stdlib]
  L147  table::contains(&factory_reg.symbols, sym_bytes)    [framework read]
  L149  vector::length(&name) + range check                 [stdlib]
  L152  vector::length(&description) + range check          [stdlib]
  L155  vector::length(&icon_url) + range check             [stdlib]
  L160  vector::borrow + prefix match (loop)                [stdlib]
  L164  fee_for_symbol_len(sym_len)                         [self pure]
  L165  coin::value(&fee)                                   [framework read]
  L166  D::D::donate_to_sp(d_reg, fee, ctx)                 [D MUTATION — fee consumed]
  L168  table::add(&mut symbols, sym_bytes, TypeName)       [factory MUTATION]
  L169  tokens_launched += 1                                [factory MUTATION]
  L171  coin_registry::set_name(currency, &cap, ...)        [framework MUTATION]
  L172  coin_registry::set_description                      [framework MUTATION]
  L173  coin_registry::set_icon_url                         [framework MUTATION]
  L174  coin_registry::delete_metadata_cap(currency, cap)   [framework MUTATION — cap consumed]
  L176  coin::total_supply(&treasury)                       [framework read]
  L177  coin::mint(&mut treasury, TOTAL_SUPPLY, ctx)        [framework MUTATION]
  L178  transfer::public_transfer(coins, sender)            [framework MUTATION]
  L179  coin_registry::make_supply_burn_only(currency, treasury)  [framework MUTATION — treasury consumed]
  L181  event::emit(TokenLaunched {...})                    [event log]
```

**Concern flagged:** L165–166 pre-mint check (L176) sits AFTER the first state mutation (L166 donate_to_sp). If `total_supply > 0`, the donation already happened before abort. **However:** Sui tx atomicity guarantees full revert on abort, including shared-object writes and event emissions. Verified: `D::Registry.sp_pool` mutation rolls back if `launch` aborts at L176. Net effect: gas wasted, no state corruption, no fund loss. ✅ acceptable but suboptimal — see Finding F-1.

**Signature match against D mainnet:** Verified `D::D::donate_to_sp(reg: &mut Registry, d_in: Coin<D>, ctx: &mut TxContext)` at `/home/rera/d/sui/sources/D.move:579`. ABI matches our call site. ✅

**Signature match against coin_registry:** Verified all `set_name`/`set_description`/`set_icon_url`/`delete_metadata_cap`/`make_supply_burn_only`/`decimals`/`symbol` against pinned framework rev `6d4ec0b0`. ✅

**Verdict:** ✅ All cross-module signatures match. State mutation order is atomicity-safe. One ordering nitpick (Finding F-1).

---

## 7. Errors

Per error code, audit reachability + test coverage:

| Code | Constant | Source line | Reachable from | Tested |
|---|---|---|---|---|
| 1 | `E_FACTORY_SEALED` | L133 | post-seal launch | ✅ `_after_seal_aborts` |
| 2 | `E_DECIMALS` | L135 | decimals != 9 | ✅ `_decimals_8_reject` |
| 3 | `E_SYMBOL_LEN` | L140 | sym len 0 or >32 | ✅ `_symbol_too_long` (gap on len=0) |
| 4 | `E_SYMBOL_BYTE` | L144 | non-printable in symbol | ✅ `_symbol_with_space` |
| 5 | `E_SYMBOL_TAKEN` | L147 | duplicate symbol | ✅ `_symbol_already_taken` |
| 6 | `E_NAME_LEN` | L150 | name len 0 or >64 | ✅ `_name_empty`, `_name_65_bytes` |
| 7 | `E_DESC_LEN` | L153 | desc len 0 or >1000 | ✅ `_desc_empty`, `_desc_too_long` |
| 8 | `E_ICON_LEN` | L156 | icon len <12 or >65_536 | ✅ `_icon_too_short`, `_icon_too_long` |
| 9 | `E_FEE_AMOUNT` | L165 | fee != tier_fee | ✅ `_fee_short`, `_fee_overpay` |
| 10 | `E_PREMINTED` | L176 | supply > 0 before mint | ✅ `_preminted` |
| 11 | `E_ALREADY_SEALED` | L110, L239 | seal twice | ✅ `_seal_twice_aborts` |
| 12 | `E_ICON_PREFIX` | L160 | icon doesn't start with `data:image/` | ✅ `_icon_https_reject`, `_icon_ipfs_reject` |

**Coverage:** 12/12 error paths exercised. 2 edges flagged in section 5 are minor.

**Implicit aborts** (not factory-defined):
- `string::utf8(name|desc|icon_url)` — aborts if bytes are invalid UTF-8. Acts as defense-in-depth UTF-8 check; framework guarantees unique abort code. Not factory's surface but worth knowing.
- `D::D::donate_to_sp` aborts with `D::E_AMOUNT` if `coin::value == 0`. Unreachable since smallest tier is `FEE_5PLUS = 10_000_000`.

**Verdict:** ✅ All explicit error codes reachable + tested. Two minor coverage gaps proposed in Findings.

---

## 8. Events

| Event | Fields | Emitted in | Sufficient for indexer? |
|---|---|---|---|
| `TokenLaunched` | creator, coin_type (TypeName), symbol, name, decimals, total_supply, fee_paid, icon_byte_len | `launch` L181 | ✅ |
| `FactorySealed` | caller | `seal` L115 (also test seal L243) | ✅ |
| `D::D::SPDonated` (cross-module) | donor, amount | `D::donate_to_sp` (sender = factory's caller, since pass-through) | ✅ |

**Notes:**
- `TokenLaunched` emits `name` as `vector<u8>` (raw input). Indexer can decode UTF-8 same way Currency stores it. Symmetric with `symbol` field.
- `icon_byte_len` is the size of icon, NOT the icon itself. Full icon lives on-chain in `Currency<T>.icon_url`. Indexer fetches Currency for full data. Avoids 64KB bloat in event log.
- `coin_type: TypeName` = full canonical type path, e.g., `0x<addr>::<module>::<struct>`. Indexer can resolve to coin object query.
- `donor` in cross-emitted `SPDonated` = `tx_context::sender(ctx)` inside `donate_to_sp`, which is the user invoking `launch` (sender preserved through PTB call). ✅ explorers will attribute the SP donation to the token creator.

**Verdict:** ✅ Events are sufficient for full off-chain reconstruction of factory state (creator, type, symbol, fee paid). No PII leak. No oversized payloads.

---

## Findings

### F-1 — Pre-mint check order [LOW / style] — ✅ RESOLVED

**Where:** `launch` body, originally line 176 vs line 166.

**Issue:** `assert!(coin::total_supply(&treasury) == 0, E_PREMINTED)` runs AFTER `D::D::donate_to_sp(d_reg, fee, ctx)` (first state mutation). On abort, donation rolls back via tx atomicity, so no fund loss. But style-wise, all read-only validations should run BEFORE any state mutation.

**Severity:** LOW — atomicity guarantees no state corruption or fund loss. Pure aesthetic / gas-efficiency concern.

**Resolution applied:** Moved `coin::total_supply(&treasury) == 0` check BEFORE `D::D::donate_to_sp`. All read-only validation now runs first; mutations follow only after every check passes. Gas-cheaper rejection on pre-minted treasury, semantically cleaner.

---

### F-2 — Coverage gap: empty symbol (len == 0) [LOW / coverage] — ✅ RESOLVED

**Where:** `tests/factory_tests.move`, no test for `make_currency_pepe(b"", ...)`.

**Issue:** `coin_registry::new_currency_with_otw` allows empty symbol (passes `is_ascii_printable!` vacuously since `vector::all!` on empty vector is true). Factory rejects via `SYMBOL_MIN_LEN = 1`. Path was reachable but untested.

**Severity:** LOW — error path existed in code, just no explicit test exercising it.

**Resolution applied:** Added `test_launch_symbol_empty` asserting `E_SYMBOL_LEN` abort when symbol bytes = `b""`.

---

### F-3 — Coverage gap: symbol byte boundary [LOW / coverage] — ✅ RESOLVED (revised)

**Where:** `tests/factory_tests.move`, originally proposed test for byte 0x7F.

**Issue (re-investigated):** `sui::ascii::is_printable_char` accepts `byte >= 0x20 && byte <= 0x7E` per stdlib (`sui-framework/packages/move-stdlib/sources/ascii.move:117`). This means `coin_registry::new_currency_with_otw` already REJECTS byte 0x7F (DEL) at the framework layer before factory sees it. Factory's stricter `0x21..=0x7E` is defense-in-depth for hypothetical alternate Currency<T> creation paths — the 0x7F path is unreachable from standard OTW publish flow.

The genuine coverage gap is on the **inclusive boundaries** (0x21 `!` and 0x7E `~`) — verifying factory does not have an off-by-one rejection at the edges.

**Severity:** LOW — boundary inclusivity is a common Move audit focus.

**Resolution applied:**
- Added `test_launch_symbol_byte_lower_boundary` (symbol `"!"`, byte 0x21) — passes accept path, factory mints.
- Added `test_launch_symbol_byte_upper_boundary` (symbol `"~"`, byte 0x7E) — passes accept path, factory mints.

The original 0x7F test was dropped as unreachable. Defense-in-depth check at factory remains for future Currency<T> creation paths that may bypass framework's `is_printable_char`.

---

### F-4 — `symbol_owner` view aborts on missing key [INFO / design] — ✅ RESOLVED (upgraded to code change)

**Where:** L213-215.

**Issue:** `symbol_owner(reg, b"NOTAKEN")` panicked with `table::EKeyDoesNotExist` instead of returning a no-result indicator.

**Severity (revised):** Upgraded from INFO to LOW once the user requested factory-layer change. Permissive views without abort surprises are safer for downstream callers (frontend, indexers, other contracts).

**Resolution applied:** Changed `symbol_owner` to return `Option<TypeName>` — returns `option::some(type)` if symbol is registered, `option::none()` otherwise. Caller no longer needs to pre-check via `symbol_taken`. Added regression assertion in `test_symbol_owner_returns_type` covering both branches (some + none).

---

### F-5 — coin_registry MetadataCap mismatch quirk [INFO / external] — ✅ DOCUMENTED (no factory action)

**Where:** Not factory's surface. `coin_registry::set_name` etc. don't validate that the passed `&MetadataCap<T>` is the SAME cap originally claimed by the `Currency<T>`.

**Issue:** If user has multiple `Currency<T>` for same T (only possible via non-OTW `new_currency<T: key>`), they could mix-and-match cap-A with currency-B. Factory inherits this quirk because it just calls coin_registry primitives.

**Severity:** INFO — external framework behavior. Can only be triggered by the user owning both caps, hurts only their own state. No factory-level exploit.

**Resolution:** Cannot fix at factory layer (would require shadowing coin_registry's API). Documented in this audit. Considered out of scope; factory faithfully passes through framework primitives. Frontend wizard never produces multi-Currency-per-T scenarios since it always uses `new_currency_with_otw` (one Currency per T forever via OTW uniqueness).

---

### F-6 — Symbol case-sensitivity [INFO / design] — ✅ DOCUMENTED (no factory action)

**Where:** Symbol Table key = exact bytes.

**Issue:** "PEPE" and "pepe" are distinct keys. User could squat both. Frontend wizard could surface this to users (warn "PEPE already taken, but pepe is available").

**Severity:** INFO — no security impact. Aptos Token Factory v1 has same behavior. Symbol identity at Sui CoinRegistry layer is also case-sensitive.

**Resolution:** Cannot fix at factory layer without imposing arbitrary normalization (lowercase only? collation order?). Each canonicalization choice introduces friction (e.g., user wants stylized casing like `pSUI` for liquid staking). Frontend wizard responsibility: surface case-collisions in UX (warn "Did you mean uppercase PEPE? Already taken.").

---

### F-7 — Icon storage cost [INFO / acceptable] — ✅ DOCUMENTED (no factory action)

**Where:** `set_icon_url` writes up to 64KB to `Currency<T>` shared object.

**Issue:** Worst-case Currency<T> object grows to ~67KB. Storage gas at ~10 MIST/byte ≈ 0.00067 SUI per launch. Every subsequent `coin_registry::burn` or read of Currency<T> loads 67KB.

**Severity:** INFO — within Sui per-object limits (256KB+). Negligible cost. Frontend pre-compresses to ≤48KB raw image typically.

**Resolution:** Cap of 65_536 bytes is locked in `ICON_MAX_LEN` per user-confirmed design (#1 caps OK). Tightening would invalidate sizes acceptable on suicoins.com convention. Frontend wizard guidance (Section "What user sees in UI" of the original design): show live size indicator, reject pre-submit if >64KB, recommend canvas downscale to 256×256 PNG (~30KB typical).

---

### F-8 — `string::utf8` failure on invalid UTF-8 inputs [INFO / defense-in-depth] — ✅ DOCUMENTED (no factory action)

**Where:** `set_name(currency, &cap, string::utf8(name))`, similarly for description and icon_url.

**Issue:** If user passes non-UTF-8 bytes, `string::utf8` aborts with framework-defined code (not `E_*` from factory). Tx reverts atomically.

**Severity:** INFO — abort is correct behavior. No corruption. Just doesn't surface a factory-level error code.

**Resolution:** Cannot meaningfully shadow `string::utf8`'s abort with a factory-level error code without reimplementing UTF-8 validation in Move (~80 LOC, audit risk). Atomic revert ensures no partial state. Frontend wizard responsibility: validate UTF-8 client-side via `TextEncoder` (browser native) before BCS-encoding bytes for the PTB. Indonesian/CJK names work natively as UTF-8.

---

## Summary

| Severity | Count | Status |
|---|---|---|
| HIGH | 1 (F-11, found self-discovered while implementing F-9) | ✅ resolved |
| MEDIUM | 2 (F-9 from user review, F-12 from R1 consolidation) | ✅ all 2 resolved |
| LOW | 6 (F-1, F-2, F-3 revised, F-4 upgraded, F-10, F-13 from R1) | ✅ all 6 resolved |
| INFO | 4 (F-5, F-6, F-7, F-8) | ✅ all 4 documented (no factory action possible) |
| **R1 external consolidation items** | 11 (all approved by user 2026-04-29) | ✅ all 11 applied |

### F-9 — User OTW package not sealed atomically [MEDIUM / Tier 3 collapse] — ✅ RESOLVED

**Where:** `launch<T>` signature, originally did not consume caller's UpgradeCap.

**Issue (raised by user post-R1):** Token security guarantee originally split into 3 tiers:
- Tier 1: Sui framework (immutable bedrock)
- Tier 2: factory locks (4 dimensions atomic at Tx3)
- **Tier 3 (variable): user's OTW package upgradeability** — user kept their own UpgradeCap. Even though Move type system + upgrade-compatibility rules made this safe in practice (existing Coin<T> values reference original type, TreasuryCap consumed → no re-mint, Currency<T> caps deleted → no metadata reissue), Tier 3 represented a non-zero attack-surface ambiguity that depended on the user's discipline (or the frontend wizard's diligence) to seal post-launch.

**Severity (user-graded):** MEDIUM. Not a fund-loss path, but a cleaner "atomic four-dimension lock" provides stronger guarantees and removes a footgun for users who forget to seal their OTW package.

**Resolution applied:**
- Added `user_upgrade_cap: UpgradeCap` parameter to `launch<T>`.
- Body now calls `package::make_immutable(user_upgrade_cap)` between pre-mint check and `donate_to_sp`.
- User's published OTW package becomes cryptographically immutable in the same atomic launch transaction.
- Tier 3 collapses into Tier 2: post-launch, the launched token is sealed across **four** dimensions (supply, metadata, factory namespace, **caller's package**), all locked in one tx.

**Test coverage:** All 28 launch call sites in tests now pass `mint_user_upgrade_cap(ts::ctx(&mut sc))` (test helper using `package::test_publish` to construct a fake UpgradeCap with `@0xDEADBEEF` package ID). Move type system guarantees `UpgradeCap` (only `key`, no `drop`) must be consumed; the launch body's `package::make_immutable(...)` is the consumer. If launch failed to consume, the build itself would fail.

### F-11 — Cross-package UpgradeCap substitution [HIGH / atomic seal bypass] — ✅ RESOLVED

**Where:** `launch<T>` body, originally consumed `user_upgrade_cap` via `package::make_immutable` without validating the cap's package matches T's defining package.

**Issue (raised post-F-9):** `UpgradeCap` is an arbitrary owned object. Anyone holding ANY UpgradeCap can pass it as `user_upgrade_cap` argument. The factory was calling `package::make_immutable(user_upgrade_cap)` without checking that the cap controls T's OTW package. Attack path:
1. User publishes legitimate OTW package P_otw containing struct T (Tx1) → receives `UpgradeCap_otw` (controls P_otw)
2. User separately publishes ANOTHER unrelated package P_other → receives `UpgradeCap_other`
3. User calls `factory::launch<T>(..., user_upgrade_cap = UpgradeCap_other, ...)`
4. Factory consumes `UpgradeCap_other` via `make_immutable` → **P_other gets sealed (irrelevant), P_otw stays upgradeable**
5. User can later upgrade P_otw, defeating the atomic 4-dimension lock guarantee

**Severity:** HIGH — directly bypasses the security claim from F-9 (atomic 4-dimension seal). The factory would emit `TokenLaunched` event suggesting full lock, but token's defining package would still be upgradeable.

**Resolution applied:**
- Added `E_UPGRADE_CAP_MISMATCH = 13` error code
- Added validation in `launch`:
  ```move
  let cap_pkg = package::upgrade_package(&user_upgrade_cap);
  let type_pkg = object::id_from_address(type_name::defining_id<T>());
  assert!(cap_pkg == type_pkg, E_UPGRADE_CAP_MISMATCH);
  package::make_immutable(user_upgrade_cap);
  ```
- `package::upgrade_package(cap)` returns the package ID the cap currently controls (after any upgrades, it returns the latest version)
- `type_name::defining_id<T>()` returns the address of the package that first introduced T (for OTW types, this is always the original publish since OTW init only fires at first publish, never via upgrade)
- For OTW pattern: `defining_id<T>` == original publish package == cap.package (no upgrade) OR cap.package's parent chain (if upgraded). Standard "user publishes OTW, immediately calls factory.launch" flow always satisfies the equality
- Added `test_launch_wrong_upgrade_cap_aborts` regression — passes UpgradeCap controlling `@0xDEADBEEF` (not factory_pepe defining package) and asserts `E_UPGRADE_CAP_MISMATCH` abort

**Edge case acknowledged:** If user upgrades their OTW package between Tx1 and Tx3 (publish → upgrade → factory.launch), `cap.package` becomes the upgraded version's ID, while `defining_id<T>()` remains the original. The check would abort. This is intentional: the standard frontend wizard flow does not upgrade between Tx1 and Tx3, so this aborts only weird/manual workflows. Forces users into the clean "publish-and-immediately-launch" pattern, preventing them from sneaking in changes between publish and seal.

### F-10 — On-chain WARNING text missing [LOW / parity] — ✅ RESOLVED

**Where:** Source had only a doc comment at the module top; D's pattern is an on-chain `WARNING: vector<u8>` constant + `read_warning()` view function.

**Issue (raised by user post-R1):** D pattern enforces explicit on-chain disclosure of properties + limitations, queryable by anyone via `read_warning()`. Factory had module doc comment only — not queryable on-chain post-deploy.

**Severity:** LOW — convention/parity. Doc comment in source is invisible after build; on-chain WARNING text is auditable forever.

**Resolution applied:**
- Added `WARNING: vector<u8>` constant (~3500 bytes) covering 12 numbered properties: 4-dimension atomic lock, symbol uniqueness scope, fee mechanics + D mainnet pkg reference, `data:image/` icon enforcement, no-deny-list, decimals=9, ASCII byte range, pre-mint guard, self-burn pattern, factory-seal effect, runtime-decoupling from factory + D, oracle-free.
- Added `public fun read_warning(): vector<u8> { WARNING }` view.
- Added `test_read_warning` regression test (verifies prefix + length > 1000 bytes).

**Resolutions applied (post-R1):**

| Finding | Type | Change |
|---|---|---|
| F-1 | factory.move reorder | Pre-mint check moved before `donate_to_sp`; all read-only validation completes before any state mutation |
| F-2 | tests | Added `test_launch_symbol_empty` (E_SYMBOL_LEN on b"") |
| F-3 (revised) | tests | Added `test_launch_symbol_byte_lower_boundary` (0x21 `!`) and `test_launch_symbol_byte_upper_boundary` (0x7E `~`); dropped phantom 0x7F test |
| F-4 (upgraded) | factory.move API | `symbol_owner` returns `Option<TypeName>` instead of aborting; test updated to cover both branches |
| F-5 | doc only | coin_registry framework quirk, faithful pass-through; frontend wizard never produces multi-Currency-per-T |
| F-6 | doc only | Symbol case-sensitivity matches Aptos v1 + Sui CoinRegistry; frontend handles UX warning |
| F-7 | doc only | Icon 64KB cap locked per user design; frontend pre-compresses |
| F-8 | doc only | string::utf8 abort is correct atomic behavior; frontend validates client-side |

**Final state:**
- **Compile:** ✅ green, 1 intentional self-transfer lint suppressed.
- **Tests:** ✅ **39/39 passing** (initial 27 + R1 fixes: empty-symbol, lower-boundary, upper-boundary, read_warning, wrong_upgrade_cap_aborts + R1 consolidation: name_invalid_utf8, desc_invalid_utf8, icon_invalid_utf8, seal_real_path, seal_wrong_factory_cap_aborts, launch_after_real_seal_aborts, launch_upgrade_cap_binding_explicit).
- **Cross-module ABI:** ✅ verified against D mainnet pkg `0x898d83f0…` + Sui framework rev pin `6d4ec0b0`.
- **Re-entrancy surface:** ✅ zero.
- **Math overflow surface:** ✅ zero.
- **State atomicity:** ✅ Sui tx atomicity covers all mutation paths; mutations now strictly after all read-only validation.
- **Per-token security:** ✅ **4-dimension atomic seal** at Tx3 commit — supply (TreasuryCap consumed), metadata (MetadataCap deleted), factory namespace (Table.add), **caller's OTW package** (`user_upgrade_cap` consumed via `make_immutable`). Tier 3 collapsed into Tier 2.
- **On-chain disclosure:** ✅ `read_warning()` returns 12-point property + limitation manifest, ~3500 bytes, queryable by any auditor or end-user.
- **Public API stability:** factory not yet deployed; signature change of `launch<T>` (added `user_upgrade_cap` arg) absorbed without breaking impact.

**Ready for external R1 audit** (6 LLM rounds: Gemini / DeepSeek / Qwen / Kimi / Grok / Claude-R2).

---

## R1 External Audit Consolidation (2026-04-29) — All 11 items applied

After 6 LLM external rounds returned (4 GREEN + 2 YELLOW; full responses in `EXTERNAL_R1_*.md`, scoreboard in `AUDIT_TRACKING.md`), user approved all 11 consolidation items in one batch. Summary:

### Source code changes

#### F-12 — Real `seal()` test path + `seal()` UpgradeCap binding [MEDIUM] — ✅ RESOLVED
**Source:** Claude-R2 MED-1, DeepSeek INFO-2 (convergent).

**Issue:** `seal()` accepted any `UpgradeCap` and called `package::make_immutable` without verifying it controls the factory's own package. Symmetric to the F-11 issue defended in `launch()`. A compromised deployer wallet, or an honest-but-mistaken deployer, could supply an UpgradeCap for an unrelated package — that other package would be sealed and the factory itself would remain upgradeable, silently breaking the design intent. Test surface only used `test_seal_without_upgrade_cap` (a `#[test_only]` bypass), leaving the real `seal()` path completely uncovered.

**Resolution applied:**
- Added `E_BAD_UPGRADE_CAP = 17`.
- Added `seal()` validation: `assert!(package::upgrade_package(&upgrade) == object::id_from_address(@darbitex_sui_token_factory), E_BAD_UPGRADE_CAP)`.
- Added `test_seal_real_path` exercising the real `seal()` with an UpgradeCap minted at `@darbitex_sui_token_factory`.
- Added `test_seal_wrong_factory_cap_aborts` (negative test; UpgradeCap at `@0xDEADBEEF` aborts `E_BAD_UPGRADE_CAP`).
- Added `test_launch_after_real_seal_aborts` (verifies post-real-seal launch attempts abort `E_FACTORY_SEALED`, exercising the full real flow rather than the test bypass).

#### F-13 — Theme A: UTF-8 validation moved to launch entry with factory error codes [LOW / UX polish] — ✅ RESOLVED
**Source:** DeepSeek INFO-1, Qwen MED-1, Kimi LOW-1, Claude-R2 LOW-3 (4 auditors converging).

**Issue:** Original code called `string::utf8(name|description|icon_url)` inside `coin_registry::set_*` invocations, which sit AFTER `package::make_immutable` and `D::donate_to_sp`. While Sui tx atomicity rolls back all mutations on a `string::utf8` abort (no actual fund loss), the abort surfaces a generic framework error code — degrading debuggability and frontend error-mapping ergonomics. Multiple auditors flagged the ordering as a "defensive pattern violation" even though they confirmed no security impact.

**Resolution applied:**
- Added `E_NAME_UTF8 = 14`, `E_DESC_UTF8 = 15`, `E_ICON_UTF8 = 16`.
- Replaced `string::utf8` in metadata writes with early `string::try_utf8` validation that converts `vector<u8>` → `Option<String>`, asserts `is_some` with factory error codes, and stores the resulting `String` for later use.
- All three UTF-8 validations now run BEFORE any state mutation (after byte-length and prefix checks, before fee, supply guard, cap binding, donate, table.add, metadata writes, mint, supply lock).
- Added 3 regression tests (`test_launch_{name,desc,icon}_invalid_utf8`) exercising each new error code with `vector[0xFF, 0xFE]` style invalid UTF-8 inputs.
- Test count: 36 → 39 with these additions.

### WARNING text expansion

Embedded three new disclosures into the on-chain `WARNING` constant readable via `read_warning()`:
1. **Pre-mint check ordering** (DeepSeek LOW-1, Grok INFO-1 misread): added explicit point (13) covering full validation-then-mutation order with clarification that all reads complete before any mutation.
2. **Upgrade-before-launch constraint** (Gemini INFO-1, Claude-R2 LOW-1): point (1) now states that `UpgradeCap.package` must equal `defining_id<T>()`, intermediate upgrades cause `E_UPGRADE_CAP_MISMATCH`, standard wizard flow (publish + launch in same wallet session) avoids this.
3. **SVG icon execution risk** (Claude-R2 INFO-2): point (4) now adds a SECURITY NOTE that `data:image/svg+xml` URIs may execute embedded `<script>` in wallets that inline-render SVG. End-users and wallet implementations should treat SVG token icons as untrusted user content.

### Positive UpgradeCap binding test (Claude-R2 HIGH-1 complement)

Added `test_launch_upgrade_cap_binding_explicit` that explicitly checks `package::upgrade_package(&cap) == object::id_from_address(type_name::defining_id<T>())` BEFORE calling launch, then exercises the full happy path with the verified cap. Combined with the existing `test_launch_wrong_upgrade_cap_aborts` (negative case), this provides cryptographically-anchored coverage of the F-11 defense.

Note on Claude-R2 HIGH-1: the underlying issue Claude-R2 identified was bundle staleness (inline test source in the bundle didn't include the `mint_user_upgrade_cap` argument added to all 28 launch sites in the live tree). The contract code itself was correct; the bundle was simply pasted from a pre-injection revision. Bundle re-synced as part of this consolidation.

### Bundle re-sync (Claude-R2 MED-2)

Re-issued `AUDIT_R1_BUNDLE.md` with:
- Inline factory source updated to current state (264 → ~270 LOC after F-12/F-13 additions).
- Inline test source synced from live tree (39 tests now in bundle, matching `sui move test` output).
- Cover letter test count corrected to 39.
- Self-audit count discrepancy (cover letter "1 MED resolved / 5 LOW resolved" vs build status "0 MED / 4 LOW") reconciled to single canonical statement.
- Added `std::type_name::defining_id` snippet to the framework reference section, closing the verifiable-claims loop (Claude-R2 LOW-2).

### Deploy runbook

Created `DEPLOY_RUNBOOK.md` covering OriginCap non-transferability and seal-in-same-wallet-session requirement (Claude-R2 INFO-1).

### Items dismissed (no action)

- Qwen HIGH-1 (TOCTOU race on symbol Table) — false positive. Sui tx atomicity rolls back `donate_to_sp` if any later step including `table::add` aborts. Independently confirmed by Gemini and Kimi. NO contract bug.
- Qwen MED-1 (UTF-8 abort post-donation) — overlaps with Theme A (F-13). Resolved by F-13.
- Qwen LOW-1 (table::add error code) — framework-level, not actionable.
- Qwen LOW-2 (WARNING ~2KB size) — intentional design tradeoff per user (Tier-2 design choice locked at #1 caps OK).
- Grok INFO-1 (claimed pre-mint check is after `make_immutable`) — misread; check is before, no action.
- Grok INFO-2/3/4, DeepSeek INFO-1, Kimi INFO-2, Claude-R2 INFO-3 — overlap, intentional design, or already documented.
