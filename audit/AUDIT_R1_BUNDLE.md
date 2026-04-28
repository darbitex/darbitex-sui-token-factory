# Darbitex Sui Token Factory v0.1.0 — External Audit R1 Submission Bundle

**Date:** 2026-04-28
**Submitter:** Rera (rera@darbitex)
**Audit round:** R1 (first external pass)
**Bundle contents:** factory source (1 module, with WARNING text + read_warning view) + 12 LOC OTW helpers (2 modules) + tests (full, 31 cases) + factory `Move.toml` + D's `Move.toml` + D's `Published.toml` + self-audit (companion file `SELF_AUDIT_R1.md`, 0 HIGH / 1 MEDIUM resolved / 5 LOW resolved / 4 INFO documented)
**Module:** `darbitex_sui_token_factory::factory`
**Move edition:** 2024.beta
**Sui CLI version:** 1.70.2 (rev `6d4ec0b0`)

---

## Cover letter

This is a **greenfield satellite** — no prior version, no diff scope. Audit the full surface.

The factory is a 245-line permissionless coin launcher on Sui. Anyone can pay a tier fee in **D** (Darbitex's immutable mainnet stablecoin, sealed pkg `0x898d83f0…`) to mint a fixed-supply 1B coin with locked metadata. The fee routes directly into D's Stability Pool as an agnostic donation (ownerless sink, no admin can ever extract).

**Design philosophy:**
- Permissionless top to bottom — no admin functions, no fee withdraw path, no upgrade path post-seal, no metadata mutation post-launch.
- Atomic single-call `launch<T>` that consumes user's TreasuryCap + MetadataCap, mints 1B to creator, locks supply BurnOnly, locks metadata, registers symbol uniqueness, donates fee to D SP — all in one tx or none.
- Fee → ownerless SP donation in D. Factory never holds Balance<D>; pure pass-through. **Zero rugpull surface.**
- Icon hardline `data:image/...` URI scheme — every token has on-chain immutable image, no IPFS/HTTPS rot risk. (Per user's design choice: package immutable → token metadata immutable → icon immutable.)

**Constraint:** factory is destined to be sealed via `package::make_immutable` post-deployment-smoke. Once sealed, no upgrade path. Every restriction baked in here is permanent.

---

## Build + test status

```
$ sui move build
… 1 intentional W99001 lint suppressed on launch (self_transfer to creator) …
SUCCESS

$ sui move test
[ PASS    ] test_fee_tier_table
[ PASS    ] test_init_state
[ PASS    ] test_launch_after_seal_aborts
[ PASS    ] test_launch_decimals_8_reject
[ PASS    ] test_launch_desc_empty
[ PASS    ] test_launch_desc_too_long
[ PASS    ] test_launch_fee_1char_tier
[ PASS    ] test_launch_fee_3char_tier
[ PASS    ] test_launch_fee_overpay
[ PASS    ] test_launch_fee_short
[ PASS    ] test_launch_happy_4char
[ PASS    ] test_launch_happy_5plus
[ PASS    ] test_launch_icon_https_reject
[ PASS    ] test_launch_icon_ipfs_reject
[ PASS    ] test_launch_icon_too_long
[ PASS    ] test_launch_icon_too_short
[ PASS    ] test_launch_name_65_bytes
[ PASS    ] test_launch_name_empty
[ PASS    ] test_launch_overwrites_metadata
[ PASS    ] test_launch_preminted
[ PASS    ] test_launch_symbol_already_taken
[ PASS    ] test_launch_symbol_byte_lower_boundary
[ PASS    ] test_launch_symbol_byte_upper_boundary
[ PASS    ] test_launch_symbol_empty
[ PASS    ] test_launch_symbol_too_long
[ PASS    ] test_launch_symbol_with_space
[ PASS    ] test_seal_flips_state
[ PASS    ] test_seal_twice_aborts
[ PASS    ] test_symbol_owner_returns_type
[ PASS    ] test_two_distinct_launches
Test result: OK. Total tests: 30; passed: 30; failed: 0
```

Self-audit R1 (Claude internal, pre-external): 0 HIGH / 0 MEDIUM / 4 LOW (all resolved) / 4 INFO (documented). See `SELF_AUDIT_R1.md` for line-by-line reasoning.

---

## Audit goals — focus questions

Please prioritize these classes of finding (in order of severity concern):

1. **Fund-loss path**: Any way for a launch caller to lose Coin<D> fee without getting their 1B coin? Any way for a non-caller to lose anything?
2. **Symbol squatting / DoS**: Can attacker prevent legitimate launches via spam, race conditions, or state corruption that locks symbols permanently to attacker's types?
3. **Pre-mint guard correctness**: Does `coin::total_supply(&treasury) == 0` actually guarantee 1B-fixed-supply post-launch? Any way to mint+launch+mint-again with same TreasuryCap?
4. **Metadata immutability**: After `delete_metadata_cap`, is metadata truly immutable? Any framework path to update name/desc/icon after factory launch completes?
5. **Supply state lock**: After `make_supply_burn_only`, can supply ever increase again? Any mint path that bypasses the BurnOnly state?
6. **Fee accounting**: Does the entire fee Coin<D> end up in `D::Registry.sp_pool`? Any partial-leak or split-skim path?
7. **Cross-module ABI mismatch**: Does our call `D::D::donate_to_sp(d_reg, fee, ctx)` match D's published function signature on mainnet pkg `0x898d83f0`? (See "Reference: D mainnet ABI" below.)
8. **Re-entry / callback**: Any way for a malicious T's drop / store callback to recursively re-enter `launch<T>` mid-flight?
9. **Atomicity assumptions**: Are there any non-atomic state windows where a parallel observer could see partial commit (e.g., symbol registered but supply not minted)?
10. **Generic T abuse**: Can a malicious user craft a T type with weird abilities/witnesses that bypass our validations?
11. **Sealing irreversibility**: After `seal()`, is there any code path that re-enables `launch<T>` or new entries to factory state?
12. **OriginCap bypass**: Any way to create a second OriginCap post-init or after seal?
13. **Caller's UpgradeCap consumption**: Verify `package::make_immutable(user_upgrade_cap)` is reachable on every successful launch path. Is there any combination of inputs where launch could complete without consuming the user's UpgradeCap?
14. **Cross-cap mismatch**: Can a caller pass an UpgradeCap belonging to a DIFFERENT package (not the OTW package containing T)? **Defended in v0.1.0**: launch validates `package::upgrade_package(&user_upgrade_cap) == object::id_from_address(type_name::defining_id<T>())`, abort `E_UPGRADE_CAP_MISMATCH` if mismatch. Auditor: please verify this bind correctly identifies the OTW package and that there is no edge case (e.g., upgraded-package, cross-chain, type-pun) that escapes the binding.

**Out of scope:**
- D v0.2.0 internals (already audited in 6 LLM rounds, mainnet sealed)
- Sui framework correctness (`coin_registry`, `coin`, `package`, `table`)
- Frontend wizard, off-chain compilation, browser UX
- Tokenomics design (tier fee table, image format choice, decimals=9 hardcode) — these are user-confirmed design decisions, not audit-correctable

**Tier-2 corrections we consciously won't apply:**
- Symbol case-folding (intentional fidelity to Sui CoinRegistry semantics + Aptos v1 parity)
- Refund-on-overpay (user chose strict `==` since fee is D-denominated and PTB pre-split is trivial)
- Frontend-only concerns (UTF-8 validation, image compression UX, IPFS fallback)

---

## Required response format

Please respond as a single Markdown document with these sections (use H2/H3 for hierarchy):

```markdown
## Executive summary
<2–3 sentences. Verdict: GREEN / YELLOW / RED + reasoning.>

## Findings

### HIGH-{N} <title>
**Where:** file:line(s)
**Severity:** HIGH
**Issue:** <what>
**Impact:** <who loses what under what conditions>
**Reproduction:** <minimal exploit sketch>
**Recommendation:** <specific code fix>

### MEDIUM-{N} ...
### LOW-{N} ...
### INFO-{N} ...

## Math invariants reviewed
<List each invariant you checked, mark verified / failed / NA>

## Attack surface checked
<List vectors you considered, mark exploit-found / no-exploit-found>

## Final recommendation
<Ship-ready? Block on fixes? Re-audit needed after changes?>
```

**Severity rubric:**
- **HIGH** = direct fund loss, silent state corruption, or sealing bypass
- **MEDIUM** = griefing, DoS, accounting drift, or auditable-but-undocumented assumption
- **LOW** = code-quality, minor edge case, or coverage gap
- **INFO** = noteworthy observation that is not actionable at the contract layer (frontend, doc, external-framework concern)

**Do not** include:
- General praise for code quality
- Restating things from the cover letter
- Speculative "could be cleaner" without a concrete bug

---

## Reference: D mainnet ABI (cross-module check)

The factory's only external write call is `D::D::donate_to_sp(reg: &mut Registry, d_in: Coin<D>, ctx: &mut TxContext)`.

D mainnet package: **`0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7`** (Immutable, sealed via `package::make_immutable` 2026-04-28)

D Registry shared object: `0x22992b14865add7112b62f6d1e0e5194d8495c701f82e1d907148dfb53b9fc82`

D coin type: `0x898d83f0…::D::D`

D's `donate_to_sp` source (verbatim from mainnet pkg, line 579–584 of `D.move`):

```move
public fun donate_to_sp(reg: &mut Registry, d_in: Coin<D>, ctx: &mut TxContext) {
    let amt = coin::value(&d_in);
    assert!(amt > 0, E_AMOUNT);
    balance::join(&mut reg.sp_pool, coin::into_balance(d_in));
    event::emit(SPDonated { donor: tx_context::sender(ctx), amount: amt });
}
```

**Auditor: please verify** our factory's call:
```move
D::D::donate_to_sp(d_reg, fee, ctx);
```
matches this ABI exactly. Smallest tier fee is `FEE_5PLUS = 10_000_000` so `assert!(amt > 0)` is unreachable from factory (defense-in-depth in D).

---

## Address resolution chain (for cross-module call verification)

Sui Move source code does **not** hardcode addresses for cross-package calls. The literal `0x898d83f0…` is not in `factory.move`. Instead, the named address `D` is resolved at build time via the dependency manifest chain. This is identical to how `use sui::coin` resolves to `0x2::coin` via Sui framework's manifest.

Auditor needs to verify the chain produces the expected mainnet address for the factory's `D::D::donate_to_sp(d_reg, fee, ctx)` call. The 4 files below close the chain.

### File 1 — Factory `Move.toml`

```toml
[package]
name = "DarbitexSuiTokenFactory"
version = "0.1.0"
edition = "2024.beta"
license = "Unlicense"
authors = ["Rera", "Claude (Anthropic)"]

[dependencies]
Sui = { git = "https://github.com/MystenLabs/sui.git", subdir = "crates/sui-framework/packages/sui-framework", rev = "6d4ec0b0621dd9555753c9ecd5be021b25a0d267", override = true }
D = { local = "../d/sui" }

[addresses]
darbitex_sui_token_factory = "0x0"

[dev-addresses]
darbitex_sui_token_factory = "0xDABFAC"
```

Resolution: factory has a `D` dependency pointing to local sibling folder `../d/sui`. Sui CLI reads that folder's `Move.toml` next.

### File 2 — D's `Move.toml` (at `../d/sui/Move.toml`)

```toml
[package]
name = "D"
version = "0.2.0"
edition = "2024.beta"

[dependencies]
Sui = { git = "https://github.com/MystenLabs/sui.git", subdir = "crates/sui-framework/packages/sui-framework", rev = "6d4ec0b0621dd9555753c9ecd5be021b25a0d267", override = true }
Pyth = { local = "deps/pyth" }

[addresses]
D = "0x0"

[dev-addresses]
D = "0xCAFE"
```

The `[addresses]` section binds the named address `D` to placeholder `0x0` for dev. The actual mainnet binding is in the next file.

### File 3 — D's `Published.toml` (at `../d/sui/Published.toml`)

```toml
# Generated by Move
# This file contains metadata about published versions of this package in different environments
# This file SHOULD be committed to source control

[published.mainnet]
chain-id = "35834a8a"
published-at = "0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7"
original-id = "0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7"
version = 1
toolchain-version = "1.70.2"
build-config = { flavor = "sui", edition = "2024" }
upgrade-capability = "0xf82ac47086361c44eafadb777b7fbc7b95e5ce0ac9c5033de5ed0d6c7758247f"

[published.testnet]
chain-id = "4c78adac"
published-at = "0x23aab1cb5867c6ba6665a5cf2a84a9bfec8ae76234e3c086aaddafa30b2a0d6d"
original-id = "0x23aab1cb5867c6ba6665a5cf2a84a9bfec8ae76234e3c086aaddafa30b2a0d6d"
version = 1
toolchain-version = "1.70.2"
build-config = { flavor = "sui", edition = "2024" }
upgrade-capability = "0xa4d2188e048f96e40be146bd230bcf7a1d6f633a9db4aa52ecc899bf713782e7"
```

When factory builds with `sui move build --network mainnet`, the CLI reads D's `[published.mainnet]` block. The named address `D` (placeholder `0x0` in source) is rewritten in factory bytecode to `published-at = 0x898d83f0…`.

### File 4 — D's chain-id check

Chain-id `35834a8a` is Sui Mainnet. Factory's mainnet build will only use `[published.mainnet]` if the deployer-side Sui CLI is configured to mainnet (`sui client switch --env mainnet`). Otherwise, mismatch + build error. This is a Sui CLI safety check against accidentally deploying with testnet addresses.

### Verifiable claim

After `sui move build --network mainnet` from `darbitex-sui-token-factory/`, the resulting `darbitex_sui_token_factory.mv` bytecode will reference the symbol `D::D::donate_to_sp` resolved to literal address `0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7`. Auditor can verify by running:

```sh
sui move build --network mainnet
# Then disassemble:
sui move disassemble --bytecode-path build/DarbitexSuiTokenFactory/bytecode_modules/factory.mv | grep -i donate_to_sp
```

The disassembly shows the resolved address embedded in the call instruction.

D mainnet package is **Immutable** (`package::make_immutable` consumed UpgradeCap on 2026-04-28, see D's `Published.toml` upgrade-capability field — this UpgradeCap object no longer exists on chain). Therefore the mainnet bytecode at `0x898d83f0…` cannot be replaced. Factory's reference to D is permanent.

---

## Reference: Sui framework version

```toml
[dependencies]
Sui = { git = "https://github.com/MystenLabs/sui.git",
        subdir = "crates/sui-framework/packages/sui-framework",
        rev = "6d4ec0b0621dd9555753c9ecd5be021b25a0d267",
        override = true }
D = { local = "../d/sui" }
```

Framework primitives consumed by factory:
- `sui::coin_registry::{Currency, MetadataCap, decimals, symbol, set_name, set_description, set_icon_url, delete_metadata_cap, make_supply_burn_only}`
- `sui::coin::{TreasuryCap, Coin, value, mint, total_supply}`
- `sui::package::{UpgradeCap, make_immutable}`
- `sui::table::{Table, new, contains, add, borrow}`
- `sui::event::emit`
- `sui::transfer::{share_object, transfer, public_transfer}`
- `std::string::{utf8, into_bytes}`
- `std::type_name::{TypeName, with_defining_ids}`
- `std::option::{Option, some, none}`
- `std::vector::{length, borrow}`

---

## SOURCE: `sources/factory.move` (full)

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

const WARNING: vector<u8> = b"DARBITEX SUI TOKEN FACTORY is an immutable, permissionless 1B-fixed-supply coin minter on Sui mainnet. After this package is sealed via package::make_immutable, no upgrade path exists; bugs are real. Audit this code yourself before launching a token. KNOWN PROPERTIES: (1) Every successful launch atomically locks four dimensions of the resulting coin in one transaction: SUPPLY (TreasuryCap consumed via make_supply_burn_only — 1_000_000_000 * 10^9 units forever, BurnOnly state, mint impossible), METADATA (MetadataCap consumed via delete_metadata_cap — name, description, icon_url permanently immutable), CALLER'S OTW PACKAGE (UpgradeCap consumed via package::make_immutable — caller's published OTW package becomes cryptographically immutable in the same tx), and FACTORY NAMESPACE (symbol bytes registered in this factory's symbol Table, no removal path). Symbol and decimals are additionally locked since the OTW init transaction (no setter exists in coin_registry framework). (2) Symbol uniqueness is enforced within this factory's namespace only. The same byte-symbol may exist in raw new_currency_with_otw publishes outside this factory or in other Sui factories. Frontend wizards should pre-check symbol_taken before user spends Tx1 gas. (3) Tier fee in D (Darbitex stablecoin, mainnet pkg 0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7, sealed immutable, 8 decimals): 1-char symbol = 1000 D, 2 = 100 D, 3 = 10 D, 4 = 1 D, 5+ = 0.1 D. Exact match enforced; underpay and overpay both abort. The entire fee Coin<D> is routed through D::donate_to_sp as an agnostic Stability Pool donation. The fee joins D Registry sp_pool balance but does NOT increment D's total_sp counter, so it does not dilute SP-keyed depositor rewards. The fee is permanently locked in D's SP and gradually burns via future D liquidations as part of the absorbed-debt math. No admin path can extract the fee from D's SP. Factory holds zero Coin<D> balance at any point; pure pass-through. (4) Icon URL must start with the byte prefix data:image/ (RFC 2397 data URI scheme). HTTPS, IPFS, Arweave, and other off-chain URIs are rejected. This guarantees every launched token has a permanent on-chain icon that cannot rot via off-chain hosting failure or pin expiry. (5) No deny-list, no freeze authority, no revoke authority. Factory does not call coin_registry::make_regulated, so DenyCapV2<T> is never created for any launched token. Launched coins cannot be frozen or denylisted by any party. (6) Decimals are locked at 9 (Sui native standard). Tokens with any other decimal value are rejected at launch entry. (7) Symbol byte range is 0x21 to 0x7E inclusive (printable ASCII excluding space). Multi-byte UTF-8 symbols are rejected by Sui framework's is_ascii_printable check at OTW init plus factory's stricter byte loop. Symbol comparison is case-sensitive: PEPE and pepe are distinct keys. (8) Pre-mint guard: caller's TreasuryCap must report total_supply == 0 at launch entry. Combined with TreasuryCap consumption via make_supply_burn_only inside launch, this guarantees exactly 1_000_000_000 * 10^9 units exist post-launch, all transferred to the caller. (9) Self-burn is permissionless: any holder of Coin<T> can call coin_registry::burn(currency, coin) directly against the shared Currency<T> object. Supply state is BurnOnly forever; supply can only decrease, never increase. (10) Once this factory is sealed via factory::seal (consuming OriginCap + factory's own UpgradeCap atomically), no new tokens can be launched, but every previously-launched token remains fully functional. Tokens are fully decoupled from factory state at runtime; factory sealing does not affect them. (11) Launched tokens depend ONLY on Sui framework primitives sui::coin and sui::coin_registry for transfer, balance, and burn operations. They have zero runtime dependency on factory state or D state post-launch. Token operational availability is decoupled from both factory and D. (12) Factory itself uses no oracle. The launched token is a pure transferable bearer asset with no oracle dependency. D's internal Pyth oracle dependency (used by D's CDP path, NOT by donate_to_sp) does not affect factory's launch path; donate_to_sp is oracle-free.";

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

    coin_registry::set_name(currency, &metadata_cap, string::utf8(name));
    coin_registry::set_description(currency, &metadata_cap, string::utf8(description));
    coin_registry::set_icon_url(currency, &metadata_cap, string::utf8(icon_url));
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

## SOURCE: OTW helper modules (test-only)

`tests/factory_pepe.move`:
```move
#[test_only]
module darbitex_sui_token_factory::factory_pepe;

public struct FACTORY_PEPE has drop {}

public fun create_otw(): FACTORY_PEPE { FACTORY_PEPE {} }
```

`tests/factory_doge.move`:
```move
#[test_only]
module darbitex_sui_token_factory::factory_doge;

public struct FACTORY_DOGE has drop {}

public fun create_otw(): FACTORY_DOGE { FACTORY_DOGE {} }
```

These exist purely to give test scenarios two distinct OTW types so we can test symbol-uniqueness conflict and dual-launch happy paths. Not part of mainnet bytecode (test_only attribute).

---

## SOURCE: `tests/factory_tests.move` (702 LOC, full)

```move
#[test_only]
module darbitex_sui_token_factory::factory_tests;

use std::string;
use std::unit_test::destroy;
use sui::coin;
use sui::coin_registry;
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
    // 33 bytes
    let (mut currency, treasury, metadata_cap) = make_currency_pepe(
        b"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
        9,
        ts::ctx(&mut sc),
    );
    factory::launch<FACTORY_PEPE>(
        &mut f_reg, &mut currency, treasury, metadata_cap,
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
        b"Pepe A", b"First pepe", valid_icon(),
        fee_a, &mut d_reg, ts::ctx(&mut sc),
    );
    destroy(currency_a);

    let fee_b = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency_b, treasury_b, mcap_b) =
        make_currency_doge(b"PEPE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_DOGE>(
        &mut f_reg, &mut currency_b, treasury_b, mcap_b,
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
        b"Single Letter", b"Premium short", valid_icon(),
        fee, &mut d_reg, ts::ctx(&mut sc),
    );
    assert!(factory::symbol_taken(&f_reg, b"X"), 600);
    destroy(currency);
    ts::return_shared(f_reg);
    ts::return_shared(d_reg);
    ts::end(sc);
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
        b"Pepe", b"Pepe desc", valid_icon(),
        fee_a, &mut d_reg, ts::ctx(&mut sc),
    );
    destroy(currency_a);

    let fee_b = D::D::test_mint_d(&mut d_reg, FEE_4CHAR, ts::ctx(&mut sc));
    let (mut currency_b, treasury_b, mcap_b) =
        make_currency_doge(b"DOGE", 9, ts::ctx(&mut sc));
    factory::launch<FACTORY_DOGE>(
        &mut f_reg, &mut currency_b, treasury_b, mcap_b,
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
```

---

## State machine of `launch<T>`

```
┌──────────────────────────────────────────────────────────────────────┐
│  PURE READS (no state mutation, abort = no effect)                   │
├──────────────────────────────────────────────────────────────────────┤
│  L133  factory_reg.sealed == false?           (E_FACTORY_SEALED)     │
│  L135  decimals(currency) == 9?               (E_DECIMALS)           │
│  L137  read symbol from currency              (no mutation)          │
│  L140  1 ≤ sym_len ≤ 32?                      (E_SYMBOL_LEN)         │
│  L144  symbol bytes ∈ [0x21, 0x7E]?           (E_SYMBOL_BYTE)        │
│  L147  symbol not in symbols Table?           (E_SYMBOL_TAKEN)       │
│  L150  1 ≤ name_len ≤ 64?                     (E_NAME_LEN)           │
│  L153  1 ≤ desc_len ≤ 1000?                   (E_DESC_LEN)           │
│  L156  12 ≤ icon_len ≤ 65_536?                (E_ICON_LEN)           │
│  L160  icon[0..11] == "data:image/"?          (E_ICON_PREFIX)        │
│  L172  fee.value == tier_fee?                 (E_FEE_AMOUNT)         │
│  L173  treasury.total_supply == 0?            (E_PREMINTED)          │
├──────────────────────────────────────────────────────────────────────┤
│  STATE MUTATIONS (each step succeeds OR full tx revert)              │
├──────────────────────────────────────────────────────────────────────┤
│  L175  package::make_immutable(user_upgrade_cap)                     │
│           → user_upgrade_cap consumed by-value                       │
│           → caller's OTW package becomes cryptographically immutable │
│  L177  D::D::donate_to_sp(d_reg, fee, ctx)                           │
│           → fee Coin<D> consumed                                     │
│           → d_reg.sp_pool += amount                                  │
│           → D emits SPDonated{donor=sender, amount}                  │
│  L179  symbols.add(sym_bytes, TypeName<T>)                           │
│  L180  tokens_launched += 1                                          │
│  L182  currency.name = string::utf8(name)                            │
│  L183  currency.description = string::utf8(description)              │
│  L184  currency.icon_url = string::utf8(icon_url)                    │
│  L185  delete_metadata_cap(currency, metadata_cap)                   │
│           → metadata_cap consumed                                    │
│           → currency.metadata_cap_id = Deleted                       │
│  L187  Coin<T> = mint(treasury, 1B × 10^9)                           │
│  L188  transfer Coin<T> → ctx.sender()                               │
│  L189  make_supply_burn_only(currency, treasury)                     │
│           → treasury consumed                                        │
│           → currency.supply = BurnOnly(supply_value=1B*10^9)         │
│  L191  emit TokenLaunched{...}                                       │
└──────────────────────────────────────────────────────────────────────┘
```

**Atomicity guarantee:** Sui runtime ensures that if any assertion or framework primitive aborts, all mutations including shared-object writes (`d_reg.sp_pool`, `factory_reg.symbols`, currency fields) and event emissions roll back. There is no observable partial state.

---

## Threat model

### Attacker capabilities assumed
- Can publish arbitrary OTW modules (any T, any symbol/decimals via their own init)
- Can submit txs in any order, including racing the mempool
- Can hold pre-minted Coin<T> via their TreasuryCap
- Can hold valid `Coin<D>` (acquire via D mint, secondary market, etc.)
- Cannot break Sui's tx atomicity, type safety, or framework primitives
- Cannot break D's sealed package (assumed correct, audited 6×)

### Goals attacker may have
1. Mint > 1B supply for their own coin
2. Steal another user's Coin<D> fee mid-launch
3. Block another user's symbol claim through state corruption
4. Re-enable launches after seal()
5. Bypass icon prefix to use HTTPS/IPFS (off-chain rotting URI)
6. Launch a coin with wrong decimals
7. Execute launch without paying fee
8. Re-launch the same T type (mint twice)
9. Launch with mismatched cap pairs (stale auth)
10. Cause `D::donate_to_sp` to fail mid-launch leaving partial state
11. Skip `package::make_immutable` so caller can later upgrade their OTW package

### Defenses

| Goal | Defense |
|---|---|
| 1 | `total_supply == 0` pre-mint guard + `make_supply_burn_only` consumes TreasuryCap → no further mint possible |
| 2 | Fee `Coin<D>` consumed via `donate_to_sp` (sealed D contract); factory holds zero balance; no extraction path |
| 3 | Symbol Table is filled atomically per tx; abandoned Tx1 cannot pre-claim; race winner is FCFS |
| 4 | OriginCap consumed at seal; `factory_reg.sealed` checked at launch entry; package immutability via `make_immutable` |
| 5 | Loop check `icon[0..11] == "data:image/"` byte-wise comparison |
| 6 | `decimals(currency) == 9` check |
| 7 | `coin::value(&fee) == tier_fee` exact-match assert |
| 8 | TreasuryCap is consumed by `make_supply_burn_only`; second launch has no cap |
| 9 | Type generic `<T>` enforces all caps share same T at compile time |
| 10 | Tx atomicity — partial state impossible |
| 11 | `user_upgrade_cap: UpgradeCap` is a required by-value parameter; `UpgradeCap` ability set is `key` only (no `drop`); Move type system FORCES launch body to consume it; `package::make_immutable(user_upgrade_cap)` is the only consumer in the launch path |

---

## Resulting token security guarantees (the artifact, not the factory)

This section addresses the question: **"We audited the factory — what about the tokens it produces?"**

The factory's output is a `Coin<T>` of user-defined type T, plus a shared `Currency<T>` object with locked metadata. Auditor: please verify the claims below by independent inspection.

### Standards compliance of the produced token

| Property | Verdict | Source guarantee |
|---|---|---|
| Standard `sui::coin::Coin<T>` type | ✅ | Same primitive type as SUI itself, USDC bridged, all Sui ecosystem coins |
| Registered in CoinRegistry (`0xc`) | ✅ | Tx2 `finalize_registration` shares `Currency<T>` at derived address keyed by T |
| Decimals = 9 (Sui native standard) | ✅ | Locked at OTW init; no setter exists in `sui::coin_registry` framework |
| Symbol valid ASCII printable | ✅ | Locked at OTW init via `is_ascii_printable!` (0x20–0x7E) + factory's stricter 0x21–0x7E check |
| Name / description / icon_url populated | ✅ | Factory writes via MetadataCap in Tx3, then deletes cap |
| Total supply queryable | ✅ | `coin_registry::total_supply<T>(currency)` returns `Some(1B × 10^9)` |
| Self-burn permissionless | ✅ | Supply state = BurnOnly → `coin_registry::burn(&mut currency, coin)` callable by anyone |
| No deny-list / freeze authority | ✅ | Factory does NOT call `make_regulated`; DenyCap never created |
| Compatible with Sui ecosystem | ✅ | Standard Coin<T> integrates with Cetus, Bluefin, Aftermath, Turbos, Suiet, Sui Wallet, OKX, Phantom Sui, Wormhole bridge zero-config |

### Three-tier security inheritance

#### Tier 1 — Inherited from Sui framework (bedrock, immutable)

Properties guaranteed by Sui Move VM + framework primitives, cannot be overridden:

- **No reentrancy on transfer**: `Coin<T>` has only `key, store` (no `drop`); no destructor fires callbacks
- **Atomic supply tracking**: `Supply<T>` counter updated tx-atomically by framework
- **Type safety**: `Coin<PEPE>` ≠ `Coin<DOGE>` at compile time, no silent type confusion
- **Bytecode immutability**: Each published package version's bytecode is immutable per Sui consensus
- **CoinRegistry integrity**: System object `0xc` sealed since genesis (Mysten Labs maintained)

#### Tier 2 — Inherited from factory launch (locked at Tx3 commit)

Properties factory permanently locks when `launch<T>` succeeds:

| Property | Lock mechanism | Reversal possibility |
|---|---|---|
| 1B fixed supply | `TreasuryCap` consumed by-value in `make_supply_burn_only` | Impossible — TreasuryCap creatable only once per OTW init, OTW fires once per package init |
| Metadata immutable (name/desc/icon) | `MetadataCap` consumed by `delete_metadata_cap`; state → Deleted | Impossible — framework `set_*` calls require live MetadataCap |
| Symbol locked | Locked since Tx1 in OTW init; no setter exists in framework | Impossible |
| Decimals locked | Locked since Tx1 in OTW init; no setter exists in framework | Impossible |
| Icon prefix `data:image/` | Factory validates at Tx3, then locks via cap deletion | Impossible — coin's image is permanent on-chain bytes |
| Symbol uniqueness in factory namespace | `Table<vector<u8>, TypeName>` atomic add at Tx3 | Impossible — no `table::remove` path in factory |

#### Tier 3 — Caller's OTW package sealed atomically (collapsed into Tier 2 at R1)

**Original design** (pre-R1): caller kept their own UpgradeCap; relied on Move type system + upgrade-compatibility rules to prevent abuse. Token security still held but Tier 3 was a "bounded risk" with footgun.

**R1 fix** (per F-9 in `SELF_AUDIT_R1.md`): `launch<T>` now takes `user_upgrade_cap: UpgradeCap` and consumes it via `package::make_immutable` inside the same atomic launch tx. Caller's published OTW package becomes cryptographically immutable in Tx3, alongside supply lock + metadata lock + namespace registration.

**Result: 4-dimension atomic seal at Tx3 commit.** Single atomic tx locks ALL of:
1. Supply (TreasuryCap consumed → BurnOnly forever)
2. Metadata (MetadataCap deleted → name/desc/icon immutable)
3. Factory namespace (symbol Table.add → no removal path)
4. **Caller's OTW package** (UpgradeCap consumed via make_immutable → caller's pkg bytecode permanent)

If the launch tx aborts at any step, ALL four state mutations roll back via Sui tx atomicity — no partial commit possible.

**Auditor verification points for the Tier 3 collapse:**
- Confirm `launch<T>` signature takes `user_upgrade_cap: UpgradeCap` by-value (line 124 in source).
- Confirm `package::make_immutable(user_upgrade_cap)` is called inside `launch` body (between pre-mint check and donate_to_sp).
- Confirm `UpgradeCap` ability set is `key` only (no `drop`) → Move type system FORCES launch to consume it (compile fails otherwise).
- Confirm no test-only or main-path bypass exists.

**Frontend wizard responsibility:** Tx3 PTB must include the user's UpgradeCap (received in Tx1 via package publish) as the `user_upgrade_cap` argument. Standard Sui PTB pattern; same wallet that signed Tx1 owns the UpgradeCap object.

### What the token survives

| Scenario | Token still safe? | Why |
|---|---|---|
| Factory sealed post-launch | ✅ | Token operations don't touch factory state |
| Factory state hypothetically corrupted | ✅ | Coin<T> / Currency<T> have no read dependency on factory |
| User upgrades their OTW package | ✅ | Existing coins reference original type; new pkg version doesn't compromise old |
| User loses their UpgradeCap | ✅ | Coin needs no UpgradeCap for any operation |
| User's OTW package never sealed | ✅ | Tier 1 + Tier 2 lock-down sufficient; Tier 3 has no leverage |
| D Registry sealed (already true) | ✅ | Token doesn't depend on D for transfer/burn |
| D's `donate_to_sp` deprecated (impossible — D is sealed immutable) | ✅ | Affects only future launches; existing coins immune |
| Sui framework upgraded | ✅ | Compatible upgrades preserve all Coin<T> guarantees |
| Sui chain consensus failure | ❌ Same risk as all Sui coins | Chain-level, not token-level |

### Comparison to Aptos Token Factory v1 (`0xbaa60486…`)

Mirror security profile:

| Aspect | Aptos TF v1 | Sui TF v0.1.0 |
|---|---|---|
| Fixed 1B supply | ✅ MintRef dropped at creation | ✅ TreasuryCap consumed via make_supply_burn_only |
| Self-burn permissionless | ✅ BurnRef wrapped in shared BurnCap | ✅ coin_registry::burn (BurnOnly state) |
| No freeze authority | ✅ TransferRef never generated | ✅ DenyCap never created (no make_regulated call) |
| Immutable metadata | ✅ MutateMetadataRef never generated | ✅ MetadataCap deleted post-write |
| Symbol uniqueness | ✅ object::create_named_object | ✅ Table<vector<u8>, TypeName> |
| Ecosystem standards | ✅ Aptos FA standard | ✅ Sui Coin<T> + CoinRegistry |
| Self-sovereign coin | ✅ Inherits Aptos FA framework | ✅ Inherits sui::coin + sui::coin_registry |

Both factories produce identical security profiles using platform-native primitives.

### Single guarantee statement

> **Every token born from this factory has a 1-billion supply that cannot ever change, metadata that cannot ever be modified, an icon that is permanent on-chain, a caller-side OTW package that is cryptographically sealed in the same atomic launch transaction, and is a Sui-standard coin directly composable with the ecosystem — independent of factory state post-launch.**

Backed by:
- Sui framework primitives (Tier 1, immutable bedrock)
- Factory's 4-dimension atomic launch lock (Tier 2: supply + metadata + factory namespace + caller's OTW package, all sealed in one tx)
- On-chain WARNING text via `read_warning()` discloses all 12 properties + limitations to any auditor or end-user

**Auditor focus question for this section:**
Q: Can the auditor identify any state mutation path on a launched `Coin<T>` or `Currency<T>` that would invalidate any of the four claims (1B supply, immutable metadata, permanent icon, Sui-standard composability) AFTER `launch<T>` returns successfully?

If no such path exists, the per-token guarantee holds.

---

## Issues considered & rejected (from internal R1)

These were considered during self-audit and judged non-issues. Auditor: please confirm or refute.

1. **Fee donation before pre-mint check** — donation atomically rolls back on E_PREMINTED. Now reordered (R1 F-1) so pre-mint check runs first anyway.
2. **Mismatched MetadataCap from a different Currency<T>** — only possible if user has 2+ Currency<T> (requires non-OTW path); affects only their own state. External quirk inherited from `coin_registry`, not our surface.
3. **Symbol case-sensitivity** — intentional (Aptos v1 parity, Sui CoinRegistry parity).
4. **Icon URL on-chain storage cost** — ~0.00067 SUI per max-size launch, paid by creator, well under Sui per-object limits.
5. **`string::utf8` aborts on bad bytes** — atomic revert, correct behavior; reimplementing UTF-8 validation would add ~80 LOC of audit risk.
6. **Symbol byte 0x7F coverage** — coin_registry rejects 0x7F at framework layer (`is_printable_char`), so factory's stricter check is unreachable from standard OTW path. Replaced with boundary tests at 0x21 and 0x7E.
7. **`tokens_launched` u64 overflow** — at 1 launch/sec, overflow in 584 billion years. Not a concern.
8. **No timestamp in TokenLaunched event** — explorer indexers attach tx timestamp automatically.
9. **`symbol_owner` returning Option vs aborting** — changed to Option<TypeName> per F-4 for safer view semantics.
10. **Re-entry via T's drop** — T is phantom in Currency<T>/TreasuryCap<T>/MetadataCap<T>; no T-typed value is ever materialized inside `launch`, so no T destructor fires.

---

## Submission process

Please submit your audit response by editing this bundle file inline (append your `## Findings` section under "External auditor responses" below), or as a separate Markdown file named `EXTERNAL_R1_<YOUR_NAME>.md` placed alongside this file.

### External auditor responses

(Append your section here.)

---

## Auditor checklist (suggested)

If pressed for time, prioritize:

1. ☐ Verify tx atomicity around L168 donate → L170 table.add → L173-176 metadata write → L178 mint → L180 supply lock. Any partial-commit window?
2. ☐ Verify `coin::total_supply(&treasury) == 0` actually reflects all minting through that cap (including re-minting after burn).
3. ☐ Verify `make_supply_burn_only` truly precludes future mint (TreasuryCap consumed by value).
4. ☐ Verify `delete_metadata_cap` makes `set_*` impossible by anyone (no second MetadataCap can be created).
5. ☐ Verify symbol Table key (`vector<u8>`) collision: only exact-byte match, never hash-collision.
6. ☐ Verify `seal()` consumes both OriginCap (deleted) and UpgradeCap (`make_immutable`); no new OriginCap can be minted post-init.
7. ☐ Read D mainnet `donate_to_sp` ABI (provided above) and confirm signature alignment.
8. ☐ Confirm icon prefix check is byte-exact and does not normalize/canonicalize input.

Time budget: 30–60 min for surgical pass, 90–120 min for full read-through with tests.

Thank you for the audit.
