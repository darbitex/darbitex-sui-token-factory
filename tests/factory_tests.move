#[test_only]
module darbitex_sui_token_factory::factory_tests;

use std::string;
use std::unit_test::destroy;
use sui::coin;
use sui::coin_registry;
use sui::package;
use sui::test_scenario::{Self as ts, Scenario};

use D::D::{Registry as DRegistry};

use darbitex_sui_token_factory::factory::{Self, FactoryRegistry};
use darbitex_sui_token_factory::factory_pepe::{Self, FACTORY_PEPE};
use darbitex_sui_token_factory::factory_doge::{Self, FACTORY_DOGE};

const DEPLOYER: address = @0xCAFE;
const ALICE: address = @0xA11CE;

const FEE_4CHAR: u64 = 100_000_000;        // 1 D
const FEE_3CHAR: u64 = 1_000_000_000;      // 10 D
const FEE_5PLUS: u64 = 10_000_000;         // 0.1 D
const FEE_1CHAR: u64 = 100_000_000_000;    // 1000 D

fun start(): Scenario {
    let mut sc = ts::begin(DEPLOYER);
    factory::init_for_testing(ts::ctx(&mut sc));
    D::D::init_for_testing(ts::ctx(&mut sc));
    sc
}

fun take_factory(sc: &mut Scenario): FactoryRegistry {
    ts::next_tx(sc, ALICE);
    ts::take_shared<FactoryRegistry>(sc)
}

fun take_d(sc: &Scenario): DRegistry {
    ts::take_shared<DRegistry>(sc)
}

fun valid_icon(): vector<u8> {
    b"data:image/png;base64,iVBORw0KGgoAAAANSUhEUg=="
}

fun mint_user_upgrade_cap<T>(ctx: &mut TxContext): package::UpgradeCap {
    package::test_publish(
        object::id_from_address(std::type_name::defining_id<T>()),
        ctx,
    )
}

fun mint_wrong_user_upgrade_cap(ctx: &mut TxContext): package::UpgradeCap {
    package::test_publish(object::id_from_address(@0xDEADBEEF), ctx)
}

fun make_currency_pepe(
    symbol: vector<u8>,
    decimals: u8,
    ctx: &mut TxContext,
): (
    coin_registry::Currency<FACTORY_PEPE>,
    coin::TreasuryCap<FACTORY_PEPE>,
    coin_registry::MetadataCap<FACTORY_PEPE>,
) {
    let (init, treasury) = coin_registry::new_currency_with_otw<FACTORY_PEPE>(
        factory_pepe::create_otw(),
        decimals,
        string::utf8(symbol),
        string::utf8(b"placeholder"),
        string::utf8(b"placeholder"),
        string::utf8(b"data:image/png;base64,placeholder"),
        ctx,
    );
    let (currency, metadata_cap) = coin_registry::finalize_unwrap_for_testing(init, ctx);
    (currency, treasury, metadata_cap)
}

fun make_currency_doge(
    symbol: vector<u8>,
    decimals: u8,
    ctx: &mut TxContext,
): (
    coin_registry::Currency<FACTORY_DOGE>,
    coin::TreasuryCap<FACTORY_DOGE>,
    coin_registry::MetadataCap<FACTORY_DOGE>,
) {
    let (init, treasury) = coin_registry::new_currency_with_otw<FACTORY_DOGE>(
        factory_doge::create_otw(),
        decimals,
        string::utf8(symbol),
        string::utf8(b"placeholder"),
        string::utf8(b"placeholder"),
        string::utf8(b"data:image/png;base64,placeholder"),
        ctx,
    );
    let (currency, metadata_cap) = coin_registry::finalize_unwrap_for_testing(init, ctx);
    (currency, treasury, metadata_cap)
}

// ---- Init / view surface ----

#[test]
fun test_init_state() {
    let mut sc = start();
    let f_reg = take_factory(&mut sc);
    assert!(factory::tokens_launched(&f_reg) == 0, 100);
    assert!(!factory::is_sealed(&f_reg), 101);
    assert!(!factory::symbol_taken(&f_reg, b"PEPE"), 102);
    ts::return_shared(f_reg);
    ts::end(sc);
}

#[test]
fun test_read_warning() {
    let w = factory::read_warning();
    let prefix = b"DARBITEX SUI TOKEN FACTORY";
    let mut i = 0;
    while (i < vector::length(&prefix)) {
        assert!(*vector::borrow(&w, i) == *vector::borrow(&prefix, i), 250);
        i = i + 1;
    };
    assert!(vector::length(&w) > 1000, 251);
}

#[test]
fun test_fee_tier_table() {
    assert!(factory::fee_for_symbol(b"X") == FEE_1CHAR, 200);
    assert!(factory::fee_for_symbol(b"XX") == 10_000_000_000, 201);
    assert!(factory::fee_for_symbol(b"XXX") == FEE_3CHAR, 202);
    assert!(factory::fee_for_symbol(b"PEPE") == FEE_4CHAR, 203);
    assert!(factory::fee_for_symbol(b"DARBITEX") == FEE_5PLUS, 204);
    assert!(factory::fee_for_symbol(b"AAAAAAAAAAAAAAAA") == FEE_5PLUS, 205);
}

// ---- Happy path ----

#[test]
fun test_launch_happy_4char() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);

    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));

    let sp_before = D::D::test_sp_pool_balance(&d_reg);

    factory::launch<FACTORY_PEPE>(
        &mut f_reg,
        &mut currency,
        treasury,
        metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Pepe Coin",
        b"The OG meme coin on Sui",
        valid_icon(),
        fee,
        &mut d_reg,
        ts::ctx(&mut sc),
    );

    assert!(factory::tokens_launched(&f_reg) == 1, 300);
    assert!(factory::symbol_taken(&f_reg, b"PEPE"), 301);
    let sp_after = D::D::test_sp_pool_balance(&d_reg);
    assert!(sp_after - sp_before == FEE_4CHAR, 302);

    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}

#[test]
fun test_launch_happy_5plus() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);

    let fee = D::D::test_mint_d(&mut d_reg, FEE_5PLUS, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"DARBSUI", 9, ts::ctx(&mut sc));

    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Darbitex Sui",
        b"Native Darbitex governance token",
        valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );

    assert!(factory::symbol_taken(&f_reg, b"DARBSUI"), 400);
    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}

// ---- Decimals reject ----

#[test, expected_failure(abort_code = factory::E_DECIMALS)]
fun test_launch_decimals_8_reject() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 8, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

// ---- Symbol checks ----

#[test, expected_failure(abort_code = factory::E_SYMBOL_LEN)]
fun test_launch_symbol_empty() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_5PLUS, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test]
fun test_launch_symbol_byte_lower_boundary() {
    // 0x21 '!' — inclusive lower edge of factory's printable range
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_1CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"!", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Bang", b"exclamation token", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    assert!(factory::symbol_taken(&f_reg, b"!"), 1100);
    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}

#[test]
fun test_launch_symbol_byte_upper_boundary() {
    // 0x7E '~' — inclusive upper edge of factory's printable range
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_1CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"~", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Tilde", b"tilde token", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    assert!(factory::symbol_taken(&f_reg, b"~"), 1200);
    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}

#[test, expected_failure(abort_code = factory::E_SYMBOL_LEN)]
fun test_launch_symbol_too_long() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_5PLUS, ts::ctx(&mut sc));
    // 33 bytes: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    let (mut currency, treasury, metadata_cap) = make_currency_pepe(
        b"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
        9,
        ts::ctx(&mut sc),
    );
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_SYMBOL_BYTE)]
fun test_launch_symbol_with_space() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_5PLUS, ts::ctx(&mut sc));
    // "PE PE" — space (0x20) inside, ASCII printable but factory stricter
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PE PE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_SYMBOL_TAKEN)]
fun test_launch_symbol_already_taken() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);

    let fee_a = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency_a, treasury_a, mcap_a) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency_a, treasury_a, mcap_a,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Pepe A", b"First pepe", valid_icon(),
        fee_a, &mut d_reg, ts::ctx(&mut sc),
    );
    destroy(currency_a);

    let fee_b = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency_b, treasury_b, mcap_b) =
        make_currency_doge(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_DOGE>(
        &mut f_reg, &mut currency_b, treasury_b, mcap_b,
        mint_user_upgrade_cap<FACTORY_DOGE>(ts::ctx(&mut sc)),
        b"Pepe B", b"Squatter pepe", valid_icon(),
        fee_b, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

// ---- Name checks ----

#[test, expected_failure(abort_code = factory::E_NAME_LEN)]
fun test_launch_name_empty() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_NAME_LEN)]
fun test_launch_name_65_bytes() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    // 65 bytes
    let name = b"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        name, b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

// ---- Description checks ----

#[test, expected_failure(abort_code = factory::E_DESC_LEN)]
fun test_launch_desc_empty() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_DESC_LEN)]
fun test_launch_desc_too_long() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    let mut desc = vector::empty<u8>();
    let mut i: u64 = 0;
    while (i < 1001) {
        vector::push_back(&mut desc, 65u8); // 'A'
        i = i + 1;
    };
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", desc, valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

// ---- Icon checks ----

#[test, expected_failure(abort_code = factory::E_ICON_LEN)]
fun test_launch_icon_too_short() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    // 11 bytes — exactly the prefix length, < ICON_MIN_LEN (12)
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc",
        b"data:image/",
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_ICON_LEN)]
fun test_launch_icon_too_long() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    let mut icon = b"data:image/";
    let mut i: u64 = 0;
    while (i < 65_526) {
        vector::push_back(&mut icon, 65u8);
        i = i + 1;
    };
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", icon,
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_ICON_PREFIX)]
fun test_launch_icon_https_reject() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc",
        b"https://example.com/pepe.png",
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_ICON_PREFIX)]
fun test_launch_icon_ipfs_reject() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc",
        b"ipfs://Qmabcd1234567890abcd1234567890",
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

// ---- Fee checks ----

#[test, expected_failure(abort_code = factory::E_FEE_AMOUNT)]
fun test_launch_fee_short() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR - 1, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_FEE_AMOUNT)]
fun test_launch_fee_overpay() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR + 1, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test]
fun test_launch_fee_3char_tier() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_3CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"ABC", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    assert!(factory::symbol_taken(&f_reg, b"ABC"), 500);
    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}

#[test]
fun test_launch_fee_1char_tier() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_1CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"X", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Single Letter", b"Premium short", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    assert!(factory::symbol_taken(&f_reg, b"X"), 600);
    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}

// ---- Cross-package UpgradeCap mismatch guard ----

#[test, expected_failure(abort_code = factory::E_UPGRADE_CAP_MISMATCH)]
fun test_launch_wrong_upgrade_cap_aborts() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    // Wrong cap: controls @0xDEADBEEF, NOT the OTW package that defines FACTORY_PEPE
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_wrong_user_upgrade_cap(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

// ---- Pre-mint guard ----

#[test, expected_failure(abort_code = factory::E_PREMINTED)]
fun test_launch_preminted() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, mut treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    let extra = coin::mint(&mut treasury, 1, ts::ctx(&mut sc));
    sui::transfer::public_transfer(extra, @0xDEAD);
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

// ---- Sealing ----

#[test]
fun test_seal_flips_state() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let origin = factory::test_mint_origin_cap(ts::ctx(&mut sc));
    factory::test_seal_without_upgrade_cap(origin, &mut f_reg, ts::ctx(&mut sc));
    assert!(factory::is_sealed(&f_reg), 700);
    ts::return_shared(f_reg);
    ts::end(sc);
}

#[test, expected_failure(abort_code = factory::E_FACTORY_SEALED)]
fun test_launch_after_seal_aborts() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let origin = factory::test_mint_origin_cap(ts::ctx(&mut sc));
    factory::test_seal_without_upgrade_cap(origin, &mut f_reg, ts::ctx(&mut sc));
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_ALREADY_SEALED)]
fun test_seal_twice_aborts() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let origin_a = factory::test_mint_origin_cap(ts::ctx(&mut sc));
    factory::test_seal_without_upgrade_cap(origin_a, &mut f_reg, ts::ctx(&mut sc));
    let origin_b = factory::test_mint_origin_cap(ts::ctx(&mut sc));
    factory::test_seal_without_upgrade_cap(origin_b, &mut f_reg, ts::ctx(&mut sc));
    abort 0
}

// ---- Metadata write verification ----

#[test]
fun test_launch_overwrites_metadata() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));

    let final_name = b"Pepe Coin Final";
    let final_desc = b"Final description set by factory";
    let final_icon = b"data:image/png;base64,FINAL_ICON_BYTES";

    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        final_name, final_desc, final_icon,
        fee, &mut d_reg, ts::ctx(&mut sc),
    );

    assert!(coin_registry::name(&currency) == string::utf8(final_name), 800);
    assert!(coin_registry::description(&currency) == string::utf8(final_desc), 801);
    assert!(coin_registry::icon_url(&currency) == string::utf8(final_icon), 802);
    assert!(coin_registry::is_metadata_cap_deleted(&currency), 803);
    assert!(coin_registry::is_supply_burn_only(&currency), 804);

    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}

// ---- Symbol owner view ----

#[test]
fun test_symbol_owner_returns_type() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );

    let owner_opt = factory::symbol_owner(&f_reg, b"PEPE");
    assert!(option::is_some(&owner_opt), 900);
    let expected = std::type_name::with_defining_ids<FACTORY_PEPE>();
    assert!(option::destroy_some(owner_opt) == expected, 901);

    let missing = factory::symbol_owner(&f_reg, b"NEVER_LAUNCHED");
    assert!(option::is_none(&missing), 902);

    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}

// ---- Two distinct successful launches ----

#[test]
fun test_two_distinct_launches() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);

    let fee_a = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency_a, treasury_a, mcap_a) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency_a, treasury_a, mcap_a,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Pepe", b"Pepe desc", valid_icon(),
        fee_a, &mut d_reg, ts::ctx(&mut sc),
    );
    destroy(currency_a);

    let fee_b = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency_b, treasury_b, mcap_b) =
        make_currency_doge(b"DOGE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_DOGE>(
        &mut f_reg, &mut currency_b, treasury_b, mcap_b,
        mint_user_upgrade_cap<FACTORY_DOGE>(ts::ctx(&mut sc)),
        b"Doge", b"Doge desc", valid_icon(),
        fee_b, &mut d_reg, ts::ctx(&mut sc),
    );
    destroy(currency_b);

    assert!(factory::tokens_launched(&f_reg) == 2, 1000);
    assert!(factory::symbol_taken(&f_reg, b"PEPE"), 1001);
    assert!(factory::symbol_taken(&f_reg, b"DOGE"), 1002);

    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}

// ---- UTF-8 validation (Theme A polish per R1 consolidation) ----

#[test, expected_failure(abort_code = factory::E_NAME_UTF8)]
fun test_launch_name_invalid_utf8() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    // 0xFF is never a valid UTF-8 start byte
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
fun test_launch_desc_invalid_utf8() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    let bad_desc = vector[0xC0u8, 0xC1u8]; // invalid UTF-8 overlong sequence
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", bad_desc, valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

#[test, expected_failure(abort_code = factory::E_ICON_UTF8)]
fun test_launch_icon_invalid_utf8() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    // Valid prefix bytes but trailing invalid UTF-8 continuation
    let mut bad_icon = b"data:image/";
    vector::push_back(&mut bad_icon, 0xFFu8);
    vector::push_back(&mut bad_icon, 0xFEu8);
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", bad_icon,
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

// ---- Real seal() path (Claude-R2 MED-1) ----

#[test]
fun test_seal_real_path() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let origin = factory::test_mint_origin_cap(ts::ctx(&mut sc));
    // Mint UpgradeCap controlling the factory's dev-resolved package address @0xDABFAC.
    // Use OriginCap's defining_id to discover factory's own pkg id at runtime
    // (matches the production seal() check pattern).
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
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let origin = factory::test_mint_origin_cap(ts::ctx(&mut sc));
    // Wrong cap: controls some other package, NOT factory's own
    let wrong_cap = package::test_publish(
        object::id_from_address(@0xDEADBEEF),
        ts::ctx(&mut sc),
    );
    factory::seal(origin, &mut f_reg, wrong_cap, ts::ctx(&mut sc));
    abort 0
}

#[test, expected_failure(abort_code = factory::E_FACTORY_SEALED)]
fun test_launch_after_real_seal_aborts() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let origin = factory::test_mint_origin_cap(ts::ctx(&mut sc));
    // Use OriginCap's defining_id to discover factory's own pkg id at runtime
    // (matches the production seal() check pattern).
    let factory_cap = package::test_publish(
        object::id_from_address(std::type_name::defining_id<factory::OriginCap>()),
        ts::ctx(&mut sc),
    );
    factory::seal(origin, &mut f_reg, factory_cap, ts::ctx(&mut sc));
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
        mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc)),
        b"Name", b"Desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    abort 0
}

// ---- Explicit UpgradeCap binding positive coverage (Claude-R2 HIGH-1 positive complement) ----

#[test]
fun test_launch_upgrade_cap_binding_explicit() {
    let mut sc = start();
    let mut f_reg = take_factory(&mut sc);
    let mut d_reg = take_d(&sc);
    let fee = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency, treasury, metadata_cap) =
        make_currency_pepe(b"PEPE", 9, ts::ctx(&mut sc));

    // Pre-launch: assert binding holds.
    let cap = mint_user_upgrade_cap<FACTORY_PEPE>(ts::ctx(&mut sc));
    let cap_pkg = package::upgrade_package(&cap);
    let type_pkg = object::id_from_address(std::type_name::defining_id<FACTORY_PEPE>());
    assert!(cap_pkg == type_pkg, 1400);

    // Launch consumes the cap via package::make_immutable.
    // Move type system enforces consumption: UpgradeCap has only `key` ability,
    // so passing it by-value into launch and not consuming would fail to compile.
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap, cap,
        b"Pepe", b"Pepe desc", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );

    assert!(factory::tokens_launched(&f_reg) == 1, 1401);
    assert!(factory::symbol_taken(&f_reg, b"PEPE"), 1402);
    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
}
