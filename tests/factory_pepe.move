#[test_only]
module darbitex_sui_token_factory::factory_pepe;

public struct FACTORY_PEPE has drop {}

public fun create_otw(): FACTORY_PEPE { FACTORY_PEPE {} }
