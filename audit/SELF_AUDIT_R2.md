# Darbitex Sui Token Factory — Self-Audit R2 (post-R1-consolidation)

**Package:** `darbitex_sui_token_factory` v0.1.0 (final pre-testnet)
**Source:** `sources/factory.move` (282 LOC, 17 error codes, 11 public functions)
**Tests:** 39 cases, all green
**Date:** 2026-04-29
**Dependencies:** `Sui` rev `6d4ec0b0`, `D` local `../d/sui` (mainnet pkg `0x898d83f0…`, sealed)
**Auditor:** Claude (self-audit, pre-testnet rehearsal)

## Scope

Re-audit after applying all 11 R1 external consolidation items. Specifically reviews:
- F-12 `seal()` UpgradeCap binding + real-path test
- F-13 Theme A: `try_utf8` early validation with factory error codes
- WARNING text expansion (pre-mint ordering, upgrade-before-launch, SVG risk)
- 7 new tests (3 UTF-8 abort tests, 3 real-seal tests, 1 explicit binding positive)

## 1. ABI surface (current)

### Public entries (2 — unchanged in count, signatures expanded)

| Function | Inputs | Outputs |
|---|---|---|
| `launch<T>` | `&mut FactoryRegistry`, `&mut Currency<T>`, `TreasuryCap<T>`, `MetadataCap<T>`, `UpgradeCap`, `vector<u8>×3 (name, desc, icon)`, `Coin<DCoin>`, `&mut DRegistry`, `&mut TxContext` | none |
| `seal` | `OriginCap`, `&mut FactoryRegistry`, `UpgradeCap` (validated to be factory's own), `&mut TxContext` | none |

### Public views (6, was 5)

`is_sealed`, `tokens_launched`, `symbol_taken`, `symbol_owner` (Option<TypeName>), `fee_for_symbol`, **`read_warning`** (new in R1).

### Test-only (3)

`init_for_testing`, `test_mint_origin_cap`, `test_seal_without_upgrade_cap`.

**Verdict:** ✅ Surface still minimal. No admin functions added. New `seal()` arg validation is invisible to callers (they pass the same UpgradeCap they already had to pass).

## 2. Args validation (post-F-13)

| Arg | New validation in `launch` |
|---|---|
| `name` | length 1–64 + `string::try_utf8` validity (E_NAME_UTF8) |
| `description` | length 1–1000 + `string::try_utf8` validity (E_DESC_UTF8) |
| `icon_url` | length 12–65_536 + prefix `data:image/` + `string::try_utf8` validity (E_ICON_UTF8) |
| `user_upgrade_cap` | `package::upgrade_package(&cap) == defining_id<T>()` (E_UPGRADE_CAP_MISMATCH) |

For `seal`:

| Arg | Validation |
|---|---|
| `upgrade` | `package::upgrade_package(&upgrade) == @darbitex_sui_token_factory` (E_BAD_UPGRADE_CAP) |

**Verdict:** ✅ All user inputs validated up-front before any state mutation. Factory error codes surface for every distinct input failure mode. UTF-8 validation no longer relies on framework abort.

## 3. Math (unchanged)

No new arithmetic introduced. Fee tier branch table, u64 increment, byte-length comparisons. Zero overflow surface.

## 4. Reentrancy (unchanged)

No new external calls. `string::try_utf8` is a stdlib utility (returns Option, no callbacks). `package::upgrade_package` is a pure read on a local arg. `package::make_immutable` is a leaf call.

**Verdict:** ✅ Zero reentrancy surface preserved.

## 5. Edges (post-F-13)

| Field | Min | Max | Test coverage |
|---|---|---|---|
| name | 1 byte + valid UTF-8 | 64 bytes | empty (0) ✅, 65 bytes ✅, **invalid UTF-8 ✅ (NEW)** |
| description | 1 byte + valid UTF-8 | 1000 bytes | empty (0) ✅, 1001 bytes ✅, **invalid UTF-8 ✅ (NEW)** |
| icon_url | 12 bytes + prefix + valid UTF-8 | 65_536 bytes | too short (11) ✅, too long (65537) ✅, https reject ✅, ipfs reject ✅, **invalid UTF-8 ✅ (NEW)** |
| symbol len | 1 | 32 | empty ✅, 33 ✅, byte boundary 0x21 ✅, byte boundary 0x7E ✅, space (0x20) reject ✅ |
| fee | exact tier | exact tier | -1 ✅, +1 ✅ |
| pre-mint supply | 0 | 0 | mint(1) before launch ✅ |
| sealed flag | false → true (irreversible) | — | flip ✅, twice abort ✅, post-seal launch ✅ |
| **`seal()` UpgradeCap pkg** | == factory pkg | — | **real seal ✅ (NEW)**, **wrong cap reject ✅ (NEW)**, **post-real-seal launch reject ✅ (NEW)** |
| **`launch<T>` UpgradeCap pkg** | == defining_id<T> | — | **mismatch reject ✅**, **explicit binding positive ✅ (NEW)** |

**Verdict:** ✅ All edges tested. Coverage gaps from R1 closed. UTF-8 + cap binding edges now exercised with both positive and negative cases.

## 6. Interactions (post-F-13 ordering)

```
launch<T> body, in execution order (line refs to current source):

  PURE READS (abort = no effect):
    L sealed gate
    L decimals == 9
    L symbol read + length + byte range + uniqueness
    L name length
    L description length
    L icon length + prefix bytes
    L name UTF-8 validity (try_utf8)            ← MOVED EARLIER per F-13
    L description UTF-8 validity                ← MOVED EARLIER per F-13
    L icon UTF-8 validity                        ← MOVED EARLIER per F-13
    L fee == tier
    L treasury.total_supply == 0
    L cap_pkg == defining_id<T>                  ← F-11

  STATE MUTATIONS:
    L package::make_immutable(user_upgrade_cap)  ← F-9 atomic seal
    L D::donate_to_sp(d_reg, fee, ctx)
    L symbols.add(sym_bytes, TypeName)
    L tokens_launched += 1
    L set_name(currency, &cap, name_str)         ← String prebuilt
    L set_description(currency, &cap, desc_str)  ← String prebuilt
    L set_icon_url(currency, &cap, icon_str)     ← String prebuilt
    L delete_metadata_cap(currency, cap)
    L mint(treasury, TOTAL_SUPPLY)
    L transfer(coins, sender)
    L make_supply_burn_only(currency, treasury)
    L emit TokenLaunched
```

`seal` body:
```
  L sealed flag check
  L cap_pkg == @darbitex_sui_token_factory       ← F-12 (NEW)
  L OriginCap destruct
  L package::make_immutable(upgrade)
  L sealed = true
  L emit FactorySealed
```

**Verdict:** ✅ All read-only validations now strictly precede any state mutation in `launch`. `seal` symmetric with `launch` defense pattern (both validate cap-package-binding before consume).

## 7. Errors (post-F-13)

17 error codes:

| Code | Constant | Source | Test |
|---|---|---|---|
| 1 | E_FACTORY_SEALED | launch | ✅ |
| 2 | E_DECIMALS | launch | ✅ |
| 3 | E_SYMBOL_LEN | launch | ✅ (empty + too long) |
| 4 | E_SYMBOL_BYTE | launch | ✅ |
| 5 | E_SYMBOL_TAKEN | launch | ✅ |
| 6 | E_NAME_LEN | launch | ✅ (empty + 65) |
| 7 | E_DESC_LEN | launch | ✅ (empty + 1001) |
| 8 | E_ICON_LEN | launch | ✅ (11 + 65537) |
| 9 | E_FEE_AMOUNT | launch | ✅ (under + over) |
| 10 | E_PREMINTED | launch | ✅ |
| 11 | E_ALREADY_SEALED | seal | ✅ |
| 12 | E_ICON_PREFIX | launch | ✅ (https + ipfs) |
| 13 | E_UPGRADE_CAP_MISMATCH | launch | ✅ |
| 14 | E_NAME_UTF8 | launch | **✅ NEW** |
| 15 | E_DESC_UTF8 | launch | **✅ NEW** |
| 16 | E_ICON_UTF8 | launch | **✅ NEW** |
| 17 | E_BAD_UPGRADE_CAP | seal | **✅ NEW** |

**Verdict:** ✅ 17/17 error codes have explicit factory namespace + test coverage. Zero generic framework aborts surface to user except as defense-in-depth.

## 8. Events (unchanged)

`TokenLaunched`, `FactorySealed`, plus cross-module `D::SPDonated`. No changes from R1.

**Verdict:** ✅ Event schema stable.

## Final state vs R1

| Metric | R1 final | R2 (post-consolidation) | Δ |
|---|---|---|---|
| Source LOC | 264 | 282 | +18 |
| Public fns | 10 | 11 | +1 (`read_warning`) |
| Error codes | 13 | 17 | +4 (UTF-8 ×3, BAD_UPGRADE_CAP ×1) |
| Test count | 32 | 39 | +7 |
| WARNING text | 12 points | 13 points + SVG note + binding constraint | expanded |
| `seal()` validation | none | E_BAD_UPGRADE_CAP cap binding | added |

## Findings (R2)

**HIGH:** 0
**MEDIUM:** 0
**LOW:** 0
**INFO:** 0

All R1 external findings closed (Qwen disputed-disposed; remaining 4 GREEN auditors unanimous on no-blockers). Source code is stable, atomicity guarantees are strict, error codes are factory-namespaced, on-chain disclosure is comprehensive.

## Verdict

✅ **READY for testnet rehearsal.**

Pre-testnet checklist:
- [x] `sui move build` green, 1 intentional self-transfer lint suppressed
- [x] `sui move test` 39/39 PASS
- [x] All R1 consolidation items applied
- [x] All read-only validation precedes state mutations
- [x] All cap-bindings (launch + seal) cryptographically anchored
- [x] WARNING text comprehensive
- [x] 4-dimension atomic seal (supply + metadata + namespace + caller pkg) test-verified
- [x] `seal()` real-path test exercises actual `make_immutable`

Next step: testnet publish + smoke launch dummy DARBITEX_SUI token + verify on-chain state matches expected. After testnet validation, regenerate audit bundle from live tree (resolves Claude-R2 MED-2 bundle staleness) and submit for R2 external rounds with testnet tx links as evidence.

---

## R2 testnet rehearsal — F-14 (CRITICAL): `@named_addr` literal not substituted at publish

**Severity:** HIGH (production-blocking, found during testnet rehearsal 2026-04-29)
**Status:** ✅ RESOLVED (source patched + tests still 39/39 + testnet re-deploy + seal verified end-to-end)

### Issue

`seal()` originally used:
```move
assert!(
    package::upgrade_package(&upgrade) == object::id_from_address(@darbitex_sui_token_factory),
    E_BAD_UPGRADE_CAP,
);
```

The named address literal `@darbitex_sui_token_factory` compiles into bytecode at the value declared in `Move.toml` (`= "0x0"` for unpublished mode). Sui CLI 1.70.2's automatic-package-management substitutes the package's SELF identifier in bytecode metadata at publish time, but **does NOT substitute address literals embedded in instruction operands**. Result:
- `cap.package` (set at publish time by Sui runtime) = actual published package ID
- `@darbitex_sui_token_factory` (compile-time baked) = `0x0` placeholder

The check ALWAYS fails in production with `E_BAD_UPGRADE_CAP`, making `seal()` non-callable on a real deployed factory.

### Why tests didn't catch it

In tests, `Move.toml` uses `[dev-addresses] darbitex_sui_token_factory = "0xDABFAC"`. The `package::test_publish` helper synthesizes UpgradeCap with `package = 0xDABFAC`, and the `@addr` literal compiles to `0xDABFAC`. Both sides of the comparison use the same compile-time constant → tests pass. Only production exposes the runtime-vs-compile-time divergence.

### Reproduction

Testnet rehearsal 2026-04-29:
1. Published factory testnet (1st pkg `0x7f2df9eb...` — abandoned).
2. Called `factory::seal(...)` with correct OriginCap + UpgradeCap (verified `cap.package = 0x7f2df9eb...` via RPC).
3. Got: `MoveAbort(... function: "seal" ..., 17) in command 0` = `E_BAD_UPGRADE_CAP`.
4. Disassembled on-chain bytecode: factory pkg ID appears 1× (header) + all-zero address appears 1× (the unsubstituted `@addr` literal).

### Resolution applied

Replaced `@named_addr` with runtime-resolved type-based self-reference:

```move
assert!(
    package::upgrade_package(&upgrade)
        == object::id_from_address(type_name::defining_id<OriginCap>()),
    E_BAD_UPGRADE_CAP,
);
```

`OriginCap` is a struct defined in factory's own module. `type_name::defining_id<OriginCap>()` returns the package ID where `OriginCap` was first introduced — i.e., factory's own published package — at runtime via type metadata (which Sui runtime knows correctly regardless of `@addr` placeholder substitution).

This is the same pattern already used in `launch<T>` for the F-11 fix:
```move
let type_pkg = object::id_from_address(type_name::defining_id<T>());
```

### Verification

1. Updated `test_seal_real_path`, `test_seal_wrong_factory_cap_aborts`, `test_launch_after_real_seal_aborts` to use `type_name::defining_id<factory::OriginCap>()` for the synthetic cap.
2. `sui move test` → 39/39 PASS.
3. Re-published fresh factory to testnet (pkg `0x98ba2c1157b5335fd7a1e745e5f335eb618e6b3a7e3c766229e027f083eb3520`).
4. Called `factory::seal(...)` → SUCCESS, `FactorySealed` event emitted (tx `4P8kmb2SKJ3KNaVA4ym7NPbKoZLoaCQspTf7A6zbVLui`).
5. `verify.ts` → ALL CHECKS PASSED (sealed=true, tokens_launched=0, WARNING=5943 bytes, UpgradeCap deleted, OriginCap deleted).

### Implications

- **Testnet rehearsal value validated.** This bug would have permanently bricked the seal flow on mainnet had we deployed without testnet first. Factory pkg would stay upgradeable forever (because seal() always aborts), violating the "4-dimension atomic seal" guarantee at the package level (ironically the one dimension F-9 was designed to add).
- **R2 audit bundle update** (post-testnet): include this finding as a case-study + verifier should confirm the `defining_id` pattern is used consistently, not `@addr` literals.
- **Pattern hardening:** ALL future Sui Move contracts in this codebase should avoid `@self_addr` literals for runtime self-reference. Use `type_name::defining_id<SomeStructInThisModule>()` instead.

### Aborted testnet artifact

Pkg `0x7f2df9ebf484156c1552845b56248057f460e0738182257a50e7e93bdc852476` is permanently un-sealable (because seal() always aborts with E_BAD_UPGRADE_CAP). It stays on testnet as orphan + abandoned. Its OriginCap + UpgradeCap remain in deployer wallet — no harm, no need to clean up. Future testnet smokes use the new pkg `0x98ba2c11...` (sealed).

### Updated final state

- **Source LOC:** 282 → 285 (+3 line comment in seal())
- **Tests:** 39/39 PASS (unchanged count, 3 tests' synthetic-cap helper updated)
- **Testnet validated end-to-end:** publish + seal + verify all green on `0x98ba2c11...`.
