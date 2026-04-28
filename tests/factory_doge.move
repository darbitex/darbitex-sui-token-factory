#[test_only]
module darbitex_sui_token_factory::factory_doge;

public struct FACTORY_DOGE has drop {}

public fun create_otw(): FACTORY_DOGE { FACTORY_DOGE {} }
