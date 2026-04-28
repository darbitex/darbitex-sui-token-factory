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
