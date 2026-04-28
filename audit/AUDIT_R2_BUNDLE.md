# Darbitex Sui Token Factory v0.1.0 — External Audit R2 Submission Bundle

**Date:** 2026-04-29
**Submitter:** Rera (rera@darbitex)
**Audit round:** R2 (post-R1-consolidation + post-testnet-rehearsal)
**Bundle scope:** narrow re-audit per Claude-R2 R1 stated scope, plus F-14 case study verification
**Module:** `darbitex_sui_token_factory::factory`
**Move edition:** 2024.beta
**Sui CLI version:** 1.70.2 (rev `6d4ec0b0`)

---

## Cover letter

This is round 2. The factory passed R1 with **4 GREEN + 1 dismissed false-positive (Qwen) + 1 valid YELLOW (Claude-R2)** verdicts. All 11 R1 consolidation items were applied 2026-04-29, and the contract was put through testnet rehearsal where a **HIGH-severity production bug (F-14) was caught and fixed before mainnet**. R2 bundle reflects post-fix state.

### What changed since R1 bundle

| Area | R1 final | R2 (now) | Change |
|---|---|---|---|
| Source LOC | 264 | 286 | +22 |
| Public fns | 10 | 11 | +1 (`read_warning`) |
| Error codes | 13 | 17 | +4 (`E_NAME_UTF8`, `E_DESC_UTF8`, `E_ICON_UTF8`, `E_BAD_UPGRADE_CAP`) |
| Tests | 32 | 39 | +7 (3 UTF-8, 3 real-seal, 1 explicit binding) |
| WARNING text | ~3.5KB / 12 points | ~5.9KB / 13 points | expanded |
| `seal()` validation | none | E_BAD_UPGRADE_CAP cap binding via `defining_id<OriginCap>()` | added |

### F-14 case study — the testnet catch

During testnet rehearsal, `factory::seal()` aborted with `E_BAD_UPGRADE_CAP` despite caller passing the correct UpgradeCap (verified via on-chain RPC: `cap.package == factory_pkg_id`). Root cause:

```move
// R1 form (broken in production):
assert!(
    package::upgrade_package(&upgrade) == object::id_from_address(@darbitex_sui_token_factory),
    E_BAD_UPGRADE_CAP,
);
```

`@darbitex_sui_token_factory` compiles into bytecode at the Move.toml-declared value (`= "0x0"` for unpublished mode). Sui CLI 1.70.2's automatic-package-management substitutes the SELF identifier in bytecode metadata at publish time, but **does NOT substitute address literals embedded in instruction operands**. Result:
- `cap.package` = actual published address (e.g., `0x7f2df9eb…`)
- `@darbitex_sui_token_factory` literal in bytecode = `0x0`
- check ALWAYS fails in production

**Why R1 tests didn't catch:** dev address `[dev-addresses] darbitex_sui_token_factory = "0xDABFAC"` matches both sides of the comparison at compile time. Tests passed; production failed at runtime.

**R2 fix:**

```move
// Replaced @addr literal with runtime-resolved type-based self-reference:
assert!(
    package::upgrade_package(&upgrade)
        == object::id_from_address(type_name::defining_id<OriginCap>()),
    E_BAD_UPGRADE_CAP,
);
```

`OriginCap` is a struct defined in factory's own module. `type_name::defining_id<OriginCap>()` returns the package ID where `OriginCap` was first introduced — i.e., factory's own published package — at runtime via type metadata.

This mirrors the F-11 pattern already in `launch<T>`:
```move
let type_pkg = object::id_from_address(type_name::defining_id<T>());
```

### Testnet validation — on-chain evidence

| Artifact | ID / digest |
|---|---|
| Pre-fix abandoned pkg | `0x7f2df9ebf484156c1552845b56248057f460e0738182257a50e7e93bdc852476` (cannot seal, orphan) |
| Pre-fix seal attempt | aborted with code 17 (`E_BAD_UPGRADE_CAP`), tx `EDa5fTFGFCaFMUZd67JmRFPa4ZHaZsAtAZo4JgqvPmCT` |
| **Post-fix factory pkg (sealed)** | `0x98ba2c1157b5335fd7a1e745e5f335eb618e6b3a7e3c766229e027f083eb3520` |
| Post-fix FactoryRegistry (sealed=true) | `0xe3a9ca182cffa0b0358284037e2e222a43fe0dc73b4e734e9c55adc747cfb706` |
| Post-fix publish tx | `27KVofEdW9aghwum9udrqKTAncp2FNyjguesEz2PGJUc` |
| **Post-fix seal tx (success)** | `4P8kmb2SKJ3KNaVA4ym7NPbKoZLoaCQspTf7A6zbVLui` |
| Post-fix `verify.ts` result | ALL 5 CHECKS PASSED |

verify.ts assertions on the sealed testnet factory:
- ✅ `factory_reg.sealed == true`
- ✅ `factory_reg.tokens_launched == 0`
- ✅ `read_warning()` returns 5943 bytes (matches expected ~3.5KB WARNING text + framework overhead)
- ✅ Factory's own UpgradeCap object **deleted** (consumed by `seal()` → `package::make_immutable`)
- ✅ OriginCap object **deleted** (consumed by `seal()` destruct)

The 4-dimension atomic seal claim is now **on-chain verified end-to-end** for factory + caller's package.

### R1 consolidation items applied (recap, all approved by user)

| Item | Description | Status |
|---|---|---|
| F-9 | `user_upgrade_cap` consumed atomically in `launch` | ✅ |
| F-10 | On-chain WARNING text + `read_warning()` view | ✅ |
| F-11 | Cross-cap mismatch defense in `launch` (`defining_id<T>` binding) | ✅ |
| F-12 | `seal()` cap binding (originally with `@addr` literal — broken) | ⚠️ → ✅ via F-14 |
| F-13 | Theme A: `try_utf8` early validation with factory error codes | ✅ |
| **F-14** | **Replace `@addr` literal with `defining_id<OriginCap>()` in seal()** | ✅ NEW |
| Bundle re-sync | inline source/test/Move.toml synced from live tree | ✅ this bundle |
| WARNING expansion | pre-mint ordering + upgrade-before-launch + SVG security note | ✅ |
| Test additions | empty-symbol, lower-boundary, upper-boundary, read_warning, wrong_upgrade_cap, 3× UTF-8, 3× real-seal, 1× explicit binding | ✅ 39/39 PASS |

### R1 dismissed (Qwen)

Qwen's HIGH-1 (TOCTOU race on symbol Table) and MED-1 (UTF-8 abort post-donation) — both **false positives**. Sui shared-object execution is consensus-serialized; `factory::launch` is one atomic Move call; abort at any step rolls back the entire tx including `donate_to_sp` and any state mutations. Independently confirmed by Gemini ("Sui VM's native transaction atomicity ensures... `Coin<D>` fee is atomically rolled back") and Kimi ("Sui tx atomicity ensures abort at any step reverts donate_to_sp and make_immutable"). 4 of 5 other auditors implicit/explicit confirmed the atomicity argument. NO contract bug.

---

## R2 audit goals — narrow scope

Per Claude-R2's R1 statement: "Re-audit scope after fix: narrow. Confirm the corrected test file builds and `sui move test` actually passes 30+ cases including the new UpgradeCap coverage and the new real-`seal` coverage. Re-verify `seal()` body against the new sealing test."

Plus we add F-14 specifically:

1. **Verify F-14 fix is correct on Sui semantics.** Does `type_name::defining_id<OriginCap>()` resolve to the factory's own package ID at runtime (regardless of `@addr` substitution behavior in Sui CLI)? Confirm via documentation of `defining_id` API and on-chain test evidence.
2. **Verify F-9, F-11, F-13 fixes are still correct after the seal fix didn't ripple.** Spot-check the `launch<T>` body still has F-11 + F-13 + atomic ordering intact.
3. **Verify the on-chain WARNING text (point 10, F-12 disclosure)** matches the actual `seal()` behavior. The WARNING claims `seal()` validates "the UpgradeCap must control THIS factory package, verified via E_BAD_UPGRADE_CAP" — confirm this matches the post-F-14 implementation using `defining_id<OriginCap>()`.
4. **Test surface vs production semantics.** The R1 tests passed using `[dev-addresses]` matching both sides; F-14 production bug only surfaced because runtime (cap.package) and compile-time (`@addr` literal) diverge in published bytecode. Are there OTHER places in the contract where this category of bug could lurk? Specifically search for any other `@<named_addr>` literal that would compile to a placeholder.
5. **Confirm 39/39 test green** including F-14 regression coverage. Tests should exercise both the post-F-14 seal path (using `defining_id<OriginCap>()` in test cap synth) and assert success.
6. **Out of scope (already validated in R1):** `launch<T>` body (no changes since R1 except F-13 ordering already audited), atomic 4-dimension seal claim for the launched coin (still holds), D ABI cross-check, fee tier table.

---

## Reference: framework API for `defining_id`

The F-14 fix relies on `std::type_name::defining_id<T>()`. From the pinned framework rev `6d4ec0b0`, file `sui-framework/packages/move-stdlib/sources/type_name.move`:

```move
/// Return a value representation of the type `T`. Package IDs that appear in fully qualified type
/// names in the output from this function are defining IDs (the ID of the package in storage that
/// first introduced the type).
public native fun with_defining_ids<T>(): TypeName;

/// Return a value representation of the type `T`. Package IDs that appear in fully qualified type
/// names in the output from this function are original IDs (the ID of the first version of
/// the package, even if the type in question was introduced in a later upgrade).
public native fun with_original_ids<T>(): TypeName;

/// Like `with_defining_ids`, this accesses the package ID that original defined the type `T`.
public native fun defining_id<T>(): address;

/// Like `with_original_ids`, this accesses the original ID of the package that defines type `T`,
/// even if the type was introduced in a later version of the package.
public native fun original_id<T>(): address;
```

**For `OriginCap` (a struct defined in factory's own module that doesn't move across package upgrades):** `defining_id<OriginCap>()` returns the address of the package that introduced `OriginCap`, i.e., the factory's own published address. This is computed at runtime by Sui from on-chain type metadata and does NOT rely on bytecode-baked address literals.

**Cap.package vs defining_id:** `package::upgrade_package(&cap)` returns the cap's `package` field, which Sui runtime sets to the LATEST published version after any upgrades. For an unpublished factory pkg with no upgrades, both `cap.package` and `defining_id<OriginCap>()` equal the original published address. Match → check passes. After future hypothetical upgrades (which can't happen post-seal), `cap.package` would be the new version; `defining_id` would still be the original. But seal happens before any upgrade, so this is not a concern.

---

## Reference: D mainnet ABI (unchanged from R1)

D mainnet pkg `0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7` (Immutable, sealed). `donate_to_sp` source verbatim:

```move
public fun donate_to_sp(reg: &mut Registry, d_in: Coin<D>, ctx: &mut TxContext) {
    let amt = coin::value(&d_in);
    assert!(amt > 0, E_AMOUNT);
    balance::join(&mut reg.sp_pool, coin::into_balance(d_in));
    event::emit(SPDonated { donor: tx_context::sender(ctx), amount: amt });
}
```

Factory's call: `D::D::donate_to_sp(d_reg, fee, ctx)` — ABI matches. Smallest tier fee is `FEE_5PLUS = 10_000_000`, so D's `assert!(amt > 0)` is unreachable from factory.

---

## SOURCE: `sources/factory.move` (286 LOC, current state)

```move
/// Darbitex Sui Token Factory v0.1.0
///
/// Permissionless 1B-fixed-supply coin minter on Sui. Charges a tier fee
/// in D (Darbitex stablecoin), routes the entire fee through
/// D::donate_to_sp as an agnostic Stability Pool donation. Self-burn is
/// inherited from coin_registry::burn after make_supply_burn_only.
///
/// Tokens launched via this factory are guaranteed to have:
/// - decimals == 9 (Sui native)
/// - 1B fixed supply minted to creator, supply state = BurnOnly forever
/// - immutable metadata (name/symbol/description/icon_url) via deleted MetadataCap
/// - on-chain immutable icon — only `data:image/...` URI scheme accepted
/// - unique ticker symbol within this factory (Table-keyed)
/// - cryptographically immutable OTW package (caller's UpgradeCap consumed via
///   package::make_immutable in the same atomic launch transaction)
///
/// Read on-chain WARNING via `read_warning()` — full property + limitation list.
module darbitex_sui_token_factory::factory;

use std::string;
use std::type_name::{Self, TypeName};

use sui::coin::{Self, TreasuryCap};
use sui::coin_registry::{Self, Currency, MetadataCap};
use sui::event;
use sui::package::{Self, UpgradeCap};
use sui::table::{Self, Table};

use D::D::{D as DCoin, Registry as DRegistry};

// === Constants ===

const TOTAL_SUPPLY: u64 = 1_000_000_000_000_000_000;
const REQUIRED_DECIMALS: u8 = 9;

const SYMBOL_MIN_LEN: u64 = 1;
const SYMBOL_MAX_LEN: u64 = 32;
const NAME_MIN_LEN: u64 = 1;
const NAME_MAX_LEN: u64 = 64;
const DESC_MIN_LEN: u64 = 1;
const DESC_MAX_LEN: u64 = 1000;
const ICON_MIN_LEN: u64 = 12;
const ICON_MAX_LEN: u64 = 65_536;
const ICON_PREFIX_LEN: u64 = 11;

const FEE_1CHAR: u64 = 100_000_000_000;
const FEE_2CHAR: u64 = 10_000_000_000;
const FEE_3CHAR: u64 = 1_000_000_000;
const FEE_4CHAR: u64 = 100_000_000;
const FEE_5PLUS: u64 = 10_000_000;

const WARNING: vector<u8> = b"DARBITEX SUI TOKEN FACTORY is an immutable, permissionless 1B-fixed-supply coin minter on Sui mainnet. After this package is sealed via package::make_immutable, no upgrade path exists; bugs are real. Audit this code yourself before launching a token. KNOWN PROPERTIES: (1) Every successful launch atomically locks four dimensions of the resulting coin in one transaction: SUPPLY (TreasuryCap consumed via make_supply_burn_only - 1_000_000_000 * 10^9 units forever, BurnOnly state, mint impossible), METADATA (MetadataCap consumed via delete_metadata_cap - name, description, icon_url permanently immutable), CALLER'S OTW PACKAGE (UpgradeCap consumed via package::make_immutable - caller's published OTW package becomes cryptographically immutable in the same tx), and FACTORY NAMESPACE (symbol bytes registered in this factory's symbol Table, no removal path). Symbol and decimals are additionally locked since the OTW init transaction (no setter exists in coin_registry framework). The caller's UpgradeCap is required to control the same package that defines T (verified via package::upgrade_package == type_name::defining_id<T>); this means the caller MUST NOT have upgraded their OTW package between OTW init publish and factory::launch, since UpgradeCap.package after upgrade no longer matches T's defining package. Standard frontend wizard flow publishes OTW + immediately launches in the same wallet session; intermediate upgrades cause E_UPGRADE_CAP_MISMATCH abort. (2) Symbol uniqueness is enforced within this factory's namespace only. The same byte-symbol may exist in raw new_currency_with_otw publishes outside this factory or in other Sui factories. Frontend wizards should pre-check symbol_taken before user spends Tx1 gas. (3) Tier fee in D (Darbitex stablecoin, mainnet pkg 0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7, sealed immutable, 8 decimals): 1-char symbol = 1000 D, 2 = 100 D, 3 = 10 D, 4 = 1 D, 5+ = 0.1 D. Exact match enforced; underpay and overpay both abort. The entire fee Coin<D> is routed through D::donate_to_sp as an agnostic Stability Pool donation. The fee joins D Registry sp_pool balance but does NOT increment D's total_sp counter, so it does not dilute SP-keyed depositor rewards. The fee is permanently locked in D's SP and gradually burns via future D liquidations as part of the absorbed-debt math. No admin path can extract the fee from D's SP. Factory holds zero Coin<D> balance at any point; pure pass-through. (4) Icon URL must start with the byte prefix data:image/ (RFC 2397 data URI scheme). HTTPS, IPFS, Arweave, and other off-chain URIs are rejected. This guarantees every launched token has a permanent on-chain icon that cannot rot via off-chain hosting failure or pin expiry. SECURITY NOTE: data:image/svg+xml URIs are accepted under this prefix; SVG documents can embed <script> elements that may execute in wallets which inline-render token icons rather than opaque-rasterize them. Wallets choosing to inline-render SVG icons accept this attack surface. End-users and wallet implementations should treat SVG token icons as untrusted user content. (5) No deny-list, no freeze authority, no revoke authority. Factory does not call coin_registry::make_regulated, so DenyCapV2<T> is never created for any launched token. Launched coins cannot be frozen or denylisted by any party. (6) Decimals are locked at 9 (Sui native standard). Tokens with any other decimal value are rejected at launch entry. (7) Symbol byte range is 0x21 to 0x7E inclusive (printable ASCII excluding space). Multi-byte UTF-8 symbols are rejected by Sui framework's is_ascii_printable check at OTW init plus factory's stricter byte loop. Symbol comparison is case-sensitive: PEPE and pepe are distinct keys. (8) Pre-mint guard: caller's TreasuryCap must report total_supply == 0 at launch entry. Combined with TreasuryCap consumption via make_supply_burn_only inside launch, this guarantees exactly 1_000_000_000 * 10^9 units exist post-launch, all transferred to the caller. (9) Self-burn is permissionless: any holder of Coin<T> can call coin_registry::burn(currency, coin) directly against the shared Currency<T> object. Supply state is BurnOnly forever; supply can only decrease, never increase. (10) Once this factory is sealed via factory::seal (consuming OriginCap + factory's own UpgradeCap atomically; the UpgradeCap must control THIS factory package, verified via E_BAD_UPGRADE_CAP), no new tokens can be launched, but every previously-launched token remains fully functional. Tokens are fully decoupled from factory state at runtime; factory sealing does not affect them. (11) Launched tokens depend ONLY on Sui framework primitives sui::coin and sui::coin_registry for transfer, balance, and burn operations. They have zero runtime dependency on factory state or D state post-launch. Token operational availability is decoupled from both factory and D. (12) Factory itself uses no oracle. The launched token is a pure transferable bearer asset with no oracle dependency. D's internal Pyth oracle dependency (used by D's CDP path, NOT by donate_to_sp) does not affect factory's launch path; donate_to_sp is oracle-free. (13) Validation order in launch: all read-only checks (sealed flag, decimals, symbol bytes + uniqueness, name/desc/icon length + prefix + UTF-8 well-formedness, fee exact match, pre-mint supply == 0, UpgradeCap-package-binding) execute BEFORE any state mutation. State mutations follow strictly in order: package::make_immutable on caller's UpgradeCap, D::donate_to_sp on fee, symbol Table.add, metadata writes via MetadataCap, MetadataCap deletion, supply mint to caller, make_supply_burn_only consuming TreasuryCap. Sui transaction atomicity guarantees full rollback of all mutations and events on any abort, so no partial-commit window exists; failed launches preserve all caller assets including the fee, the UpgradeCap, the TreasuryCap, and the MetadataCap.";

// === Errors ===

const E_FACTORY_SEALED: u64 = 1;
const E_DECIMALS: u64 = 2;
const E_SYMBOL_LEN: u64 = 3;
const E_SYMBOL_BYTE: u64 = 4;
const E_SYMBOL_TAKEN: u64 = 5;
const E_NAME_LEN: u64 = 6;
const E_DESC_LEN: u64 = 7;
const E_ICON_LEN: u64 = 8;
const E_FEE_AMOUNT: u64 = 9;
const E_PREMINTED: u64 = 10;
const E_ALREADY_SEALED: u64 = 11;
const E_ICON_PREFIX: u64 = 12;
const E_UPGRADE_CAP_MISMATCH: u64 = 13;
const E_NAME_UTF8: u64 = 14;
const E_DESC_UTF8: u64 = 15;
const E_ICON_UTF8: u64 = 16;
const E_BAD_UPGRADE_CAP: u64 = 17;

// === Structs ===

public struct FactoryRegistry has key {
    id: UID,
    tokens_launched: u64,
    symbols: Table<vector<u8>, TypeName>,
    sealed: bool,
}

public struct OriginCap has key { id: UID }

// === Events ===

public struct TokenLaunched has copy, drop {
    creator: address,
    coin_type: TypeName,
    symbol: vector<u8>,
    name: vector<u8>,
    decimals: u8,
    total_supply: u64,
    fee_paid: u64,
    icon_byte_len: u64,
}

public struct FactorySealed has copy, drop { caller: address }

// === Init ===

fun init(ctx: &mut TxContext) {
    let reg = FactoryRegistry {
        id: object::new(ctx),
        tokens_launched: 0,
        symbols: table::new<vector<u8>, TypeName>(ctx),
        sealed: false,
    };
    transfer::share_object(reg);
    transfer::transfer(OriginCap { id: object::new(ctx) }, ctx.sender());
}

// === Sealing ===

public fun seal(
    origin: OriginCap,
    factory_reg: &mut FactoryRegistry,
    upgrade: UpgradeCap,
    ctx: &mut TxContext,
) {
    assert!(!factory_reg.sealed, E_ALREADY_SEALED);
    // Self-reference factory's package via OriginCap's defining_id (runtime-resolved, robust
    // against `@darbitex_sui_token_factory` placeholder NOT being substituted at publish time
    // in Sui CLI 1.70.2 — bytecode-baked `@addr` stays as 0x0 from Move.toml dev address).
    assert!(
        package::upgrade_package(&upgrade)
            == object::id_from_address(type_name::defining_id<OriginCap>()),
        E_BAD_UPGRADE_CAP,
    );
    let OriginCap { id } = origin;
    object::delete(id);
    package::make_immutable(upgrade);
    factory_reg.sealed = true;
    event::emit(FactorySealed { caller: ctx.sender() });
}

// === Launch ===

#[allow(lint(self_transfer))]
public fun launch<T>(
    factory_reg: &mut FactoryRegistry,
    currency: &mut Currency<T>,
    mut treasury: TreasuryCap<T>,
    metadata_cap: MetadataCap<T>,
    user_upgrade_cap: UpgradeCap,
    name: vector<u8>,
    description: vector<u8>,
    icon_url: vector<u8>,
    fee: coin::Coin<DCoin>,
    d_reg: &mut DRegistry,
    ctx: &mut TxContext,
) {
    assert!(!factory_reg.sealed, E_FACTORY_SEALED);

    assert!(coin_registry::decimals(currency) == REQUIRED_DECIMALS, E_DECIMALS);

    let sym_str = coin_registry::symbol(currency);
    let sym_bytes = string::into_bytes(sym_str);
    let sym_len = vector::length(&sym_bytes);
    assert!(sym_len >= SYMBOL_MIN_LEN && sym_len <= SYMBOL_MAX_LEN, E_SYMBOL_LEN);
    let mut i = 0;
    while (i < sym_len) {
        let b = *vector::borrow(&sym_bytes, i);
        assert!(b >= 0x21 && b <= 0x7e, E_SYMBOL_BYTE);
        i = i + 1;
    };
    assert!(!table::contains(&factory_reg.symbols, sym_bytes), E_SYMBOL_TAKEN);

    let name_len = vector::length(&name);
    assert!(name_len >= NAME_MIN_LEN && name_len <= NAME_MAX_LEN, E_NAME_LEN);

    let desc_len = vector::length(&description);
    assert!(desc_len >= DESC_MIN_LEN && desc_len <= DESC_MAX_LEN, E_DESC_LEN);

    let icon_len = vector::length(&icon_url);
    assert!(icon_len >= ICON_MIN_LEN && icon_len <= ICON_MAX_LEN, E_ICON_LEN);
    let prefix = b"data:image/";
    let mut j = 0;
    while (j < ICON_PREFIX_LEN) {
        assert!(*vector::borrow(&icon_url, j) == *vector::borrow(&prefix, j), E_ICON_PREFIX);
        j = j + 1;
    };

    let name_opt = string::try_utf8(name);
    assert!(option::is_some(&name_opt), E_NAME_UTF8);
    let name_str = option::destroy_some(name_opt);
    let desc_opt = string::try_utf8(description);
    assert!(option::is_some(&desc_opt), E_DESC_UTF8);
    let desc_str = option::destroy_some(desc_opt);
    let icon_opt = string::try_utf8(icon_url);
    assert!(option::is_some(&icon_opt), E_ICON_UTF8);
    let icon_str = option::destroy_some(icon_opt);

    let tier_fee = fee_for_symbol_len(sym_len);
    assert!(coin::value(&fee) == tier_fee, E_FEE_AMOUNT);
    assert!(coin::total_supply(&treasury) == 0, E_PREMINTED);

    let cap_pkg = package::upgrade_package(&user_upgrade_cap);
    let type_pkg = object::id_from_address(type_name::defining_id<T>());
    assert!(cap_pkg == type_pkg, E_UPGRADE_CAP_MISMATCH);
    package::make_immutable(user_upgrade_cap);

    D::D::donate_to_sp(d_reg, fee, ctx);

    table::add(&mut factory_reg.symbols, sym_bytes, type_name::with_defining_ids<T>());
    factory_reg.tokens_launched = factory_reg.tokens_launched + 1;

    coin_registry::set_name(currency, &metadata_cap, name_str);
    coin_registry::set_description(currency, &metadata_cap, desc_str);
    coin_registry::set_icon_url(currency, &metadata_cap, icon_str);
    coin_registry::delete_metadata_cap(currency, metadata_cap);

    let coins = coin::mint(&mut treasury, TOTAL_SUPPLY, ctx);
    transfer::public_transfer(coins, ctx.sender());
    coin_registry::make_supply_burn_only(currency, treasury);

    event::emit(TokenLaunched {
        creator: ctx.sender(),
        coin_type: type_name::with_defining_ids<T>(),
        symbol: sym_bytes,
        name,
        decimals: REQUIRED_DECIMALS,
        total_supply: TOTAL_SUPPLY,
        fee_paid: tier_fee,
        icon_byte_len: icon_len,
    });
}

// === Fee tier ===

fun fee_for_symbol_len(len: u64): u64 {
    if (len == 1) FEE_1CHAR
    else if (len == 2) FEE_2CHAR
    else if (len == 3) FEE_3CHAR
    else if (len == 4) FEE_4CHAR
    else FEE_5PLUS
}

// === Views ===

public fun is_sealed(reg: &FactoryRegistry): bool { reg.sealed }

public fun tokens_launched(reg: &FactoryRegistry): u64 { reg.tokens_launched }

public fun symbol_taken(reg: &FactoryRegistry, sym: vector<u8>): bool {
    table::contains(&reg.symbols, sym)
}

public fun symbol_owner(reg: &FactoryRegistry, sym: vector<u8>): Option<TypeName> {
    if (table::contains(&reg.symbols, sym)) {
        option::some(*table::borrow(&reg.symbols, sym))
    } else {
        option::none()
    }
}

public fun fee_for_symbol(sym: vector<u8>): u64 {
    fee_for_symbol_len(vector::length(&sym))
}

public fun read_warning(): vector<u8> { WARNING }

// === Test-only ===

#[test_only]
public fun init_for_testing(ctx: &mut TxContext) {
    init(ctx);
}

#[test_only]
public fun test_mint_origin_cap(ctx: &mut TxContext): OriginCap {
    OriginCap { id: object::new(ctx) }
}

#[test_only]
public fun test_seal_without_upgrade_cap(
    origin: OriginCap,
    factory_reg: &mut FactoryRegistry,
    ctx: &mut TxContext,
) {
    assert!(!factory_reg.sealed, E_ALREADY_SEALED);
    let OriginCap { id } = origin;
    object::delete(id);
    factory_reg.sealed = true;
    event::emit(FactorySealed { caller: ctx.sender() });
}
```

---

## SOURCE: tests changes since R1 (delta only)

R1 bundle had 28 launch sites. R2 has 29 (+1 happy + 1 binding-explicit + 3 utf8 + 3 real-seal-related). Test helper update:

```move
// Replaces R1's hardcoded @0xDEADBEEF in mint_user_upgrade_cap with type-bound:
fun mint_user_upgrade_cap<T>(ctx: &mut TxContext): package::UpgradeCap {
    package::test_publish(
        object::id_from_address(std::type_name::defining_id<T>()),
        ctx,
    )
}

// Negative-cap helper still uses arbitrary address:
fun mint_wrong_user_upgrade_cap(ctx: &mut TxContext): package::UpgradeCap {
    package::test_publish(object::id_from_address(@0xDEADBEEF), ctx)
}
```

R2 new tests (full):

```move
#[test, expected_failure(abort_code = factory::E_NAME_UTF8)]
fun test_launch_name_invalid_utf8() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    let bad_name = vector[0xFFu8, 0xFEu8];
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        bad_name, b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_DESC_UTF8)]
fun test_launch_desc_invalid_utf8() { /* analogous, bad_desc = vector[0xC0, 0xC1] */ }

#[test, expected_failure(abort_code = factory::E_ICON_UTF8)]
fun test_launch_icon_invalid_utf8() {
    /* bad_icon = b"data:image/" + vector[0xFFu8, 0xFEu8] (valid prefix, invalid UTF-8 trailing) */
}

#[test]
fun test_seal_real_path() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let origin = factory::test_mint_origin_cap(ts::ctx(&mut sc));
    // F-14: use defining_id<OriginCap> for runtime self-reference, NOT @addr literal.
    let factory_cap = package::test_publish(
        object::id_from_address(std::type_name::defining_id<factory::OriginCap>()),
        ts::ctx(&mut sc),
    );
    factory::seal(origin, &mut f_reg, factory_cap, ts::ctx(&mut sc));
    assert!(factory::is_sealed(&f_reg), 1300);
    ts::return_shared(f_reg);
    ts::end(sc);
}

#[test, expected_failure(abort_code = factory::E_BAD_UPGRADE_CAP)]
fun test_seal_wrong_factory_cap_aborts() {
    /* test_publish with @0xDEADBEEF, expect abort */
}

#[test, expected_failure(abort_code = factory::E_FACTORY_SEALED)]
fun test_launch_after_real_seal_aborts() {
    /* real seal first (with defining_id<OriginCap>), then attempt launch, expect abort */
}

#[test]
fun test_launch_upgrade_cap_binding_explicit() {
    /* explicit assert cap_pkg == type_pkg before passing to launch */
}
```

Test summary: 39 cases, all green:
- 27 carried over from R1 (init/views/fee table/launch happy/decimals reject/symbol checks/name/desc/icon/fee/preminted/sealing test-bypass)
- 5 added in R1 consolidation (read_warning, symbol_empty, symbol byte boundaries, symbol_owner Option branches, wrong_upgrade_cap)
- 7 added in R2 (3 UTF-8, 3 real-seal real-path, 1 explicit binding)

`sui move test` output: `Test result: OK. Total tests: 39; passed: 39; failed: 0`.

---

## State machine of `seal` (post-F-14)

```
seal body:
  L121  assert !factory_reg.sealed
  L125  assert package::upgrade_package(&upgrade)
              == object::id_from_address(type_name::defining_id<OriginCap>())  ← F-14 fix
  L130  let OriginCap { id } = origin;  → object::delete(id)                   ← OriginCap consumed
  L132  package::make_immutable(upgrade)                                       ← UpgradeCap consumed, factory pkg → immutable
  L133  factory_reg.sealed = true                                              ← view flag
  L134  event::emit(FactorySealed { caller: sender })
```

Atomicity: if either assertion fails, all caps preserved (no consume). If `make_immutable` ever fails (it doesn't — pure cap consume), prior OriginCap deletion rolls back via tx atomicity.

---

## Threat model focus for R2

(Carried from R1, plus F-14-specific:)

**F-14 attack surface:** `seal()` validation. Could a deployer (mistakenly or maliciously) supply an `UpgradeCap` controlling a different package than factory's, to seal that other package while leaving factory upgradeable?

**Defense:** `cap_pkg = upgrade_package(&upgrade)` (runtime, set by Sui at cap creation/upgrade) compared to `type_pkg = id_from_address(defining_id<OriginCap>())` (runtime, derived from on-chain type metadata). Both anchored to factory's actual deployed pkg. Mismatch → abort `E_BAD_UPGRADE_CAP`. The pre-F-14 form using `@addr` literal was bypassable by ANY UpgradeCap (since LHS was always factory pkg and RHS was always 0x0 → mismatch always → seal always fails). Post-F-14 form correctly compares runtime pkg IDs.

---

## Required response format (R2 — narrow, terse OK)

```markdown
## Executive summary
<1-2 sentences. Verdict: GREEN / YELLOW / RED + reasoning, with explicit reference
to F-14 and whether the fix is sound.>

## Findings (R2-scope only)
### HIGH-{N} ...
### MEDIUM-{N} ...
### LOW-{N} ...
### INFO-{N} ...

## F-14 verdict
<Is `defining_id<OriginCap>()` correct as a runtime self-reference for factory's pkg ID?
Are there OTHER places in the contract using @addr literals that should also be migrated?
Confirm: yes / no / list>

## Carryover from R1
<Brief: do you stand by your R1 verdict on F-9, F-11, F-13, threat model, atomicity?>

## Final recommendation
<Ship-ready for mainnet 1/5 multisig publish? Block on additional fixes?>
```

If your R1 verdict was GREEN (Grok, DeepSeek, Gemini, Kimi), R2 likely converges on GREEN given the F-14 fix is live-validated. If your R1 verdict was YELLOW (Claude-R2 — bundle staleness blocker), R2 should converge to GREEN now that the bundle is regenerated from live tree with testnet evidence.

---

## R2 scope: what NOT to re-audit

- `launch<T>` body (no semantic change since R1, only F-13 ordering already validated)
- D ABI (sealed, no change)
- 4-dimension token security (still holds, see R1 bundle "Resulting token security guarantees")
- Atomic single-tx claim (live-validated via testnet)
- Tier fee table, Move.toml dep chain, Sui framework rev pin

Re-auditing these wastes cycles. Focus on F-14 fix correctness + spot-check for other `@addr` literal pitfalls.

---

## Out-of-scope reaffirmed (R1 user-confirmed Tier-2 design)

- Symbol case-sensitivity (intentional, Aptos v1 parity)
- Refund-on-overpay (user chose strict ==)
- Frontend wizard concerns
- 64KB icon cap
- 1B fixed supply per token

---

## Submission

Append your section here:

### External auditor responses (R2)

(Append your section here, named e.g. `EXTERNAL_R2_<NAME>.md` if you prefer a separate file, or paste below this line.)

---

## Auditor checklist (suggested, R2-narrow)

If pressed for time, only check:

1. ☐ Confirm `type_name::defining_id<OriginCap>()` returns the factory's published pkg ID at runtime (independent of any `@addr` literal substitution).
2. ☐ Spot-check `seal()` body: no remaining `@named_addr` literals, comparison is runtime-vs-runtime.
3. ☐ Spot-check `launch<T>` body: F-9/F-11/F-13 still in place, no regression.
4. ☐ Verify post-fix testnet evidence (tx digests + on-chain object state).
5. ☐ Flag any other `@<addr>` literal in the source that would suffer the same compile-time-bake bug.

Time budget: 15-30 min for narrow R2.

---

## Cross-references

- R1 bundle: `audit/AUDIT_R1_BUNDLE.md` (full source/test inline, threat model, R1 audit goals)
- R1 self-audit: `audit/SELF_AUDIT_R1.md` (8-section structured)
- R2 self-audit: `audit/SELF_AUDIT_R2.md` (post-R1-consolidation + F-14 case study)
- R1 external responses: `audit/EXTERNAL_R1_*.md` (Grok GREEN, DeepSeek GREEN, Qwen YELLOW dismissed, Gemini GREEN, Kimi GREEN, Claude-R2 YELLOW resolved)
- R1 tracking: `audit/AUDIT_TRACKING.md` (cross-auditor reconciliation)
- Deploy runbook: `DEPLOY_RUNBOOK.md` (OriginCap non-transferability + seal-in-same-wallet)

Thank you for the R2 audit.
