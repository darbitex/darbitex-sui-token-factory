/// Smoke-test OTW package for Darbitex Sui Token Factory.
/// Symbol: "DARBSUITEST" (11 chars, fee tier 0.1 D).
/// Decimals: 9. Placeholder name/desc/icon — factory overwrites in Tx3.
module darb_sui_test::DARBSUITEST;

use std::string;
use sui::coin_registry;

public struct DARBSUITEST has drop {}

fun init(otw: DARBSUITEST, ctx: &mut TxContext) {
    let (initializer, treasury) = coin_registry::new_currency_with_otw<DARBSUITEST>(
        otw,
        9,
        string::utf8(b"DARBSUITEST"),
        string::utf8(b"placeholder-name"),
        string::utf8(b"placeholder-desc"),
        string::utf8(b"data:image/png;base64,placeholder"),
        ctx,
    );
    let cap = coin_registry::finalize(initializer, ctx);
    transfer::public_transfer(treasury, ctx.sender());
    transfer::public_transfer(cap, ctx.sender());
}
