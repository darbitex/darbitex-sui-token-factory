# Deploy Scripts — Darbitex Sui Token Factory

Scripts for testnet rehearsal + mainnet deploy of `darbitex_sui_token_factory::factory`.

## Layout

```
deploy-scripts/
├── README.md           # this file
├── package.json        # @mysten/sui SDK
├── tsconfig.json
├── helpers.ts          # shared keypair + RPC + D mainnet/testnet IDs
├── publish.sh          # Tx0: publish factory itself
├── publish-otw.sh      # Tx1: publish dummy DARBSUITEST OTW (smoke target)
├── smoke.ts            # Tx2 finalize_registration + Tx3 factory.launch
├── seal.ts             # Tx4 factory::seal (consumes OriginCap + UpgradeCap atomically)
├── verify.ts           # post-deploy state assertions
└── dummy-otw/
    ├── Move.toml
    └── sources/
        └── DARBSUITEST.move    # 11-char symbol → fee tier 0.1 D
```

## Pre-requisites

- Sui CLI (`sui --version` ≥ 1.70).
- Active env: `sui client switch --env testnet|mainnet`.
- Active address holds:
  - SUI for gas (~1 SUI for full smoke).
  - At least one `Coin<D>` ≥ tier fee (`DARBSUITEST` is 11 chars → 0.1 D = 10_000_000 raw).
- Node 20+ for TS scripts; `cd deploy-scripts && npm install` once.

### How to acquire `Coin<D>` for smoke fee

- **Mainnet:** call `D::open_trove` with SUI collateral. D mainnet pkg `0x898d83f0…` has Pyth oracle for SUI/USD; standard CDP mint flow works.
- **Testnet:** D testnet (`0x23aab1cb…`) has no working mint path because Pyth has no SUI/USD feed on testnet. You need to acquire D testnet via an alternate route (e.g., dev faucet, prior test mint, or skip smoke and validate factory deploy mechanics only).

## Flow (testnet rehearsal)

```bash
sui client switch --env testnet
sui client gas                                  # confirm SUI balance

cd deploy-scripts
./publish.sh                                    # → publish-output.testnet.json

# OPTIONAL full smoke (needs Coin<D> on testnet):
./publish-otw.sh                                # → otw-publish.testnet.json
npm install                                     # first time
npx ts-node smoke.ts                            # finalize + launch dummy DARBSUITEST

npx ts-node seal.ts                             # consume OriginCap + UpgradeCap atomically
npx ts-node verify.ts                           # confirm sealed=true + supply locked + cap consumed
```

If skipping smoke on testnet, jump from `publish.sh` directly to `seal.ts` to validate the
real `seal()` path mechanics on-chain. `verify.ts` will skip section 5 if `otw-publish.testnet.json`
doesn't exist.

## Flow (mainnet)

Per `feedback_mainnet_deploy_sop`:

```bash
sui client switch --env mainnet
# Use 1/5 multisig wallet as active address
./publish.sh                                    # 1/5 multisig signs publish

./publish-otw.sh                                # publish dummy OTW from same wallet
npx ts-node smoke.ts                            # full launch with real D fee
npx ts-node seal.ts                             # 1/5 multisig signs seal
npx ts-node verify.ts                           # green checkmarks expected

# Bump multisig 1/5 → 3/5 (off-chain ceremony, no on-chain effect since pkg already immutable)
```

## Critical safety constraints

1. **`OriginCap` is non-transferable** (`key` only, no `store`). It stays in the wallet that ran `publish.sh`. Same wallet must run `seal.ts`.
2. **Run `seal.ts` BEFORE rotating deployer keys.** Lost keys before seal = factory never sealed (still operational, but factory bytecode upgrade window stays open).
3. **`seal()` validates `package::upgrade_package(&cap) == @darbitex_sui_token_factory`** (E_BAD_UPGRADE_CAP). The script supplies the right cap from the publish receipt; manual cap mix-up will abort cleanly.
4. **`launch()` validates caller's UpgradeCap matches `defining_id<T>`** (E_UPGRADE_CAP_MISMATCH). Smoke uses dummy-otw's own UpgradeCap from the publish receipt; this binding is asserted in tests + on-chain.
5. **Factory's WARNING text** discloses 13 properties on-chain — query via `factory::read_warning()` if anyone questions immutability or atomic-seal claims.

## Output files (gitignored recommended)

- `publish-output.<env>.json` — factory IDs + tx digests
- `publish-raw.<env>.json` — full publish tx receipt
- `otw-publish.<env>.json` — dummy OTW IDs
- `otw-publish-raw.<env>.json` — full OTW publish tx receipt
- `node_modules/` — npm installs

These are environment-specific deploy artifacts and should not be committed unless you want to publish them as audit evidence (e.g., for the R2 audit bundle).

## Troubleshooting

- **`No ED25519 keypair matches active address`**: keypair stored in non-ed25519 scheme; check `~/.sui/sui_config/sui.keystore`.
- **`Could not locate shared Currency<...> after finalize_registration`**: framework version mismatch; verify `coin_registry::finalize_registration` in pinned rev `6d4ec0b0`.
- **`No Coin<D> in wallet ... with balance >= 10_000_000`**: acquire D first (see "How to acquire `Coin<D>`" above), or set `D_COIN_ID=<id>` env var to specify exact coin.
- **`E_BAD_UPGRADE_CAP` on seal**: deployer wallet doesn't have the factory's own UpgradeCap, or mixed up with another package's. Check `publish-output.<env>.json::upgrade_cap_id` matches an UpgradeCap in active wallet.
- **`E_UPGRADE_CAP_MISMATCH` on launch**: smoke OTW UpgradeCap doesn't control the OTW package containing T. Did you upgrade the dummy-otw package between `publish-otw.sh` and `smoke.ts`? Don't.
