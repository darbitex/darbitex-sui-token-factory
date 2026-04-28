# Darbitex Sui Token Factory — Deploy Runbook

**Package:** `darbitex_sui_token_factory` v0.1.0
**Status:** pre-testnet (post-R1 consolidation)

## Pre-deploy checklist

- [ ] `sui move build` green
- [ ] `sui move test` 39/39 PASS
- [ ] `Move.toml` D dep points to `../d/sui` (D mainnet pkg `0x898d83f0…` sealed immutable)
- [ ] Self-audit R2 GREEN (`audit/SELF_AUDIT_R2.md`)
- [ ] R1 external rounds reviewed (`audit/EXTERNAL_R1_*.md`)

## Critical operational constraints

### OriginCap is non-transferable

The factory's `OriginCap` struct has **only the `key` ability, no `store`**. Per Sui type system, only the `init` function can construct it (private struct construction), and once `init` transfers it to `ctx.sender()`, no public function in the factory exposes a transfer path. External callers cannot use `transfer::public_transfer` on it.

**Consequence:** `OriginCap` is permanently bound to the deployer wallet that originally published the package. **If the deployer's keys are lost between publish and seal, the factory remains permanently un-sealed** (still operational; launches still work, but the factory's own upgrade path stays open until `seal()` is called).

### Seal-in-same-wallet-session requirement

**MANDATORY**: invoke `factory::seal(...)` from the same wallet that deployed the factory, **before any key rotation**. The seal flow:

1. Deploy factory (publish package). UpgradeCap and OriginCap go to deployer wallet.
2. (Optional) Run mainnet smoke test: launch one dummy token via `factory::launch<T>(...)` to verify end-to-end flow on real D.
3. Call `factory::seal(origin_cap, &mut factory_reg, factory_upgrade_cap, ctx)` from the SAME wallet.
   - Consumes `OriginCap` (object::delete).
   - Consumes factory's own `UpgradeCap` (`package::make_immutable`).
   - Sets `factory_reg.sealed = true`.
   - Validates `package::upgrade_package(&upgrade) == @darbitex_sui_token_factory` (E_BAD_UPGRADE_CAP) — defense against deployer mistake or compromised wallet.

After seal:
- Factory bytecode is cryptographically immutable (cannot be upgraded).
- New launches blocked (E_FACTORY_SEALED on subsequent calls).
- Previously-launched tokens unaffected (they have zero runtime dependency on factory state).
- Deployer wallet keys can now be rotated, lost, or destroyed without operational impact.

## Mainnet deploy SOP

Per `feedback_mainnet_deploy_sop.md`: 1/5 multisig publish → smoke → seal immutable → raise to 3/5.

```bash
# 1. Switch to mainnet
sui client switch --env mainnet

# 2. Verify D mainnet pkg accessible (sanity check)
sui client object 0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7

# 3. Publish factory (use 1/5 multisig as sender)
sui client publish --gas-budget 500000000 \
    /home/rera/darbitex-sui-token-factory

# Capture from publish output:
# - Factory package ID (call this $FACTORY_PKG)
# - FactoryRegistry shared object ID (call this $FACTORY_REG)
# - OriginCap ID (in deployer wallet)
# - UpgradeCap ID (in deployer wallet)

# 4. Smoke test: launch a dummy DARBITEX_SUI token
#    (See deploy-scripts/smoke.ts for full PTB script)

# 5. Seal factory — atomic OriginCap + UpgradeCap consume
sui client call \
    --package $FACTORY_PKG \
    --module factory \
    --function seal \
    --args $ORIGIN_CAP_ID $FACTORY_REG $UPGRADE_CAP_ID \
    --gas-budget 50000000

# 6. Verify post-seal state
sui client object $FACTORY_REG  # sealed: true
# UpgradeCap object should no longer exist on chain (consumed by make_immutable)

# 7. Bump multisig to 3/5 (deployer side)
```

## Post-seal verification

End users should verify factory is sealed before submitting a launch PTB:

```move
// On-chain check via view function
let sealed: bool = factory::is_sealed(factory_reg);
assert!(sealed, ...); // user-side guard
```

Or via Sui RPC:
```bash
sui client object $FACTORY_REG --json | jq '.content.fields.sealed'
# expected: true
```

## What NOT to do

- ❌ DO NOT rotate deployer wallet keys before calling `seal()`.
- ❌ DO NOT call `seal()` from a different wallet (will fail — OriginCap not in that wallet).
- ❌ DO NOT supply an UpgradeCap from a different package to `seal()` (will abort `E_BAD_UPGRADE_CAP`).
- ❌ DO NOT call `make_immutable` directly on the factory's UpgradeCap outside of `factory::seal` — this would seal the factory bytecode but leave `factory_reg.sealed = false`, creating a state where new launches are still possible but the package can never be patched. Use the `seal()` entry point so both OriginCap and the sealed flag flip atomically.

## Frontend wizard requirements

User-facing wizard for token launches must:

1. **Pre-check `factory::is_sealed(reg) == true`** before exposing the launch UI. If false, refuse to launch (factory still has upgrade window — caller should not trust an unsealed factory).
2. **Pre-check `factory::symbol_taken(reg, sym) == false`** before user spends Tx1 gas.
3. **Generate OTW Move source from user inputs** (ticker → embedded; name/desc/icon set later via factory).
4. **Compile + publish OTW package (Tx1)** — wallet prompts user to sign publish tx.
5. **Promote Currency<T> via `coin_registry::finalize_registration` (Tx2)** — anyone can call.
6. **Launch via `factory::launch<T>` (Tx3 PTB)** — wallet prompts user to sign with all caps + fee. PTB MUST include the user's UpgradeCap from Tx1.
7. **Validate UTF-8** of name/desc/icon client-side via `TextEncoder` before BCS-encoding for Tx3 to avoid wasted gas on `E_*_UTF8` aborts.
8. **No upgrade between Tx1 and Tx3** — wizard must not allow user to publish a new version of the OTW package between publish and launch (would abort `E_UPGRADE_CAP_MISMATCH`).

## Resume keywords

- `lanjut sui token factory testnet` — testnet publish + smoke
- `lanjut sui token factory mainnet` — mainnet 1/5 → smoke → seal → 3/5
- `lanjut sui token factory frontend wizard` — frontend OTW generator + 3-tx PTB orchestrator
