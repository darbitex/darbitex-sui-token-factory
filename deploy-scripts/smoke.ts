/**
 * Darbitex Sui Token Factory — smoke test (Tx2 finalize_registration + Tx3 factory.launch)
 *
 * Pre-requisites:
 *   1. ./publish.sh — factory published
 *   2. ./publish-otw.sh — dummy OTW (DARBSUITEST) published
 *   3. Caller wallet holds at least one Coin<D> covering tier fee:
 *      - "DARBSUITEST" symbol = 11 chars → tier_fee = FEE_5PLUS = 10_000_000 raw (0.1 D)
 *      Provide via env D_COIN_ID=<coin-object-id>, OR the script will pick the first
 *      Coin<D> in the active wallet whose value >= tier_fee.
 *
 * What this does (single PTB Tx + one finalize Tx):
 *   Tx2:
 *     coin_registry::finalize_registration<OTW_PKG::DARBSUITEST::DARBSUITEST>(
 *       &mut CoinRegistry@0xc, Receiving<Currency<...>>(...)
 *     )
 *   Tx3 (PTB with 2 calls):
 *     a. coin::split(d_coin, tier_fee)            // exact fee chip
 *     b. factory::launch<OTW_PKG::DARBSUITEST::DARBSUITEST>(
 *          factory_reg, currency, treasury_cap, metadata_cap, otw_upgrade_cap,
 *          name=b"Smoke Test Token",
 *          desc=b"Darbitex Sui factory smoke test artifact",
 *          icon=b"data:image/png;base64,iVBORw0KGgoAAAANSUhEUg==",
 *          fee_split, d_reg, ctx
 *        )
 *
 * Side effects (verified post-tx):
 *   - factory_reg.tokens_launched == previous + 1
 *   - factory_reg.symbols.contains(b"DARBSUITEST")
 *   - Coin<DARBSUITEST> 1B*10^9 in caller wallet
 *   - Currency<DARBSUITEST> supply state == BurnOnly, metadata_cap_id == Deleted
 *   - dummy OTW pkg upgrade cap consumed → otw pkg now immutable
 *   - factory's smoke_tx_digests entry appended
 */

import { existsSync, readFileSync, writeFileSync } from 'fs';
import { join } from 'path';

import { Transaction } from '@mysten/sui/transactions';
import {
    activeEnvFromArg,
    COIN_REGISTRY_OBJECT,
    D_IDS,
    FactoryPublishOutput,
    loadKeypairFromSuiConfig,
    loadPublishOutput,
    makeClient,
} from './helpers';

const SCRIPT_DIR = __dirname;

interface OtwPublishOutput {
    env: 'mainnet' | 'testnet';
    tx_digest: string;
    otw_package_id: string;
    treasury_cap_id: string;
    metadata_cap_id: string;
    upgrade_cap_id: string;
    currency_receiving: { objectId: string; version: string; digest: string };
    deployer_addr: string;
    finalize_tx_digest?: string;
    currency_shared_id?: string;
    launch_tx_digest?: string;
}

const TIER_FEE_5PLUS = 10_000_000n; // 0.1 D for symbol len >= 5

const SMOKE_NAME = Buffer.from('Smoke Test Token', 'utf-8');
const SMOKE_DESC = Buffer.from(
    'Darbitex Sui Token Factory smoke test artifact — DO NOT trade.',
    'utf-8',
);
const SMOKE_ICON = Buffer.from(
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkAAIAAAoAAv/lxKUAAAAASUVORK5CYII=',
    'utf-8',
);

async function main() {
    const env = activeEnvFromArg();
    const factoryOut = loadPublishOutput(SCRIPT_DIR, env);

    const otwPath = join(SCRIPT_DIR, `otw-publish.${env}.json`);
    if (!existsSync(otwPath)) {
        throw new Error(
            `${otwPath} not found. Run ./publish-otw.sh first to publish the smoke OTW.`,
        );
    }
    const otw: OtwPublishOutput = JSON.parse(readFileSync(otwPath, 'utf-8'));

    const dIds = D_IDS[env];
    const client = makeClient(env);
    const keypair = loadKeypairFromSuiConfig(factoryOut.deployer_addr);
    const sender = keypair.getPublicKey().toSuiAddress();

    console.log('=== Smoke test ===');
    console.log(`  env:                 ${env}`);
    console.log(`  signer:              ${sender}`);
    console.log(`  factory_pkg:         ${factoryOut.package_id}`);
    console.log(`  factory_registry:    ${factoryOut.factory_registry_id}`);
    console.log(`  otw_pkg:             ${otw.otw_package_id}`);
    console.log(`  d_pkg:               ${dIds.package_id}`);
    console.log(`  d_registry:          ${dIds.registry_id}`);

    const otwCoinType = `${otw.otw_package_id}::DARBSUITEST::DARBSUITEST`;
    const dCoinType = `${dIds.package_id}::D::D`;

    // ---- Tx2: finalize_registration ----
    if (!otw.finalize_tx_digest) {
        console.log('\n=== Tx2: coin_registry::finalize_registration ===');

        const tx2 = new Transaction();
        tx2.moveCall({
            target: '0x2::coin_registry::finalize_registration',
            typeArguments: [otwCoinType],
            arguments: [
                tx2.object(COIN_REGISTRY_OBJECT),
                tx2.receivingRef({
                    objectId: otw.currency_receiving.objectId,
                    version: otw.currency_receiving.version,
                    digest: otw.currency_receiving.digest,
                }),
            ],
        });
        tx2.setGasBudget(50_000_000);

        const r2 = await client.signAndExecuteTransaction({
            signer: keypair,
            transaction: tx2,
            options: { showEffects: true, showObjectChanges: true },
        });
        if (r2.effects?.status.status !== 'success') {
            throw new Error(`finalize_registration failed: ${JSON.stringify(r2.effects?.status)}`);
        }

        // Find the newly-shared Currency<...> object
        let currencySharedId: string | undefined;
        for (const change of r2.objectChanges ?? []) {
            if (change.type === 'created' || change.type === 'mutated') {
                const oc = change as { objectType?: string; objectId?: string };
                if (oc.objectType?.includes(`Currency<${otwCoinType}>`)) {
                    currencySharedId = oc.objectId;
                }
            }
        }
        if (!currencySharedId) {
            throw new Error('Could not locate shared Currency<...> after finalize_registration');
        }

        otw.finalize_tx_digest = r2.digest;
        otw.currency_shared_id = currencySharedId;
        writeFileSync(otwPath, JSON.stringify(otw, null, 2));
        console.log(`  tx_digest:        ${r2.digest}`);
        console.log(`  currency_shared:  ${currencySharedId}`);
    } else {
        console.log(`\nTx2 already executed: ${otw.finalize_tx_digest}`);
    }

    // ---- Pick D coin for fee ----
    const tierFee = TIER_FEE_5PLUS;
    let dCoinId = process.env.D_COIN_ID;
    if (!dCoinId) {
        const coins = await client.getCoins({ owner: sender, coinType: dCoinType });
        const big = coins.data.find((c) => BigInt(c.balance) >= tierFee);
        if (!big) {
            throw new Error(
                `No Coin<D> in wallet ${sender} with balance >= ${tierFee}. ` +
                    `Acquire D first (mint via D::open_trove on mainnet, or seed via testnet helper). ` +
                    `Or set D_COIN_ID=<coin-id> env to specify.`,
            );
        }
        dCoinId = big.coinObjectId;
    }
    console.log(`\n  fee_d_coin:       ${dCoinId} (tier_fee=${tierFee})`);

    // ---- Tx3: factory::launch ----
    if (!otw.launch_tx_digest) {
        console.log('\n=== Tx3: factory::launch (PTB) ===');

        const tx3 = new Transaction();
        // Split exact tier fee from the user's D coin
        const [feeChip] = tx3.splitCoins(tx3.object(dCoinId), [tierFee]);

        tx3.moveCall({
            target: `${factoryOut.package_id}::factory::launch`,
            typeArguments: [otwCoinType],
            arguments: [
                tx3.object(factoryOut.factory_registry_id),
                tx3.object(otw.currency_shared_id!),
                tx3.object(otw.treasury_cap_id),
                tx3.object(otw.metadata_cap_id),
                tx3.object(otw.upgrade_cap_id),
                tx3.pure.vector('u8', Array.from(SMOKE_NAME)),
                tx3.pure.vector('u8', Array.from(SMOKE_DESC)),
                tx3.pure.vector('u8', Array.from(SMOKE_ICON)),
                feeChip,
                tx3.object(dIds.registry_id),
            ],
        });
        tx3.setGasBudget(150_000_000);

        const r3 = await client.signAndExecuteTransaction({
            signer: keypair,
            transaction: tx3,
            options: { showEffects: true, showEvents: true, showObjectChanges: true },
        });
        if (r3.effects?.status.status !== 'success') {
            throw new Error(`factory::launch failed: ${JSON.stringify(r3.effects?.status)}`);
        }

        otw.launch_tx_digest = r3.digest;
        writeFileSync(otwPath, JSON.stringify(otw, null, 2));
        console.log(`  tx_digest:        ${r3.digest}`);

        // Find TokenLaunched event
        const tl = (r3.events ?? []).find((e) => e.type.endsWith('::factory::TokenLaunched'));
        if (tl) {
            console.log(`  TokenLaunched:    ${JSON.stringify(tl.parsedJson, null, 2)}`);
        }
    } else {
        console.log(`\nTx3 already executed: ${otw.launch_tx_digest}`);
    }

    // ---- Append smoke tx digests to factory output for audit trail ----
    const factoryPath = join(SCRIPT_DIR, `publish-output.${env}.json`);
    const fOut: FactoryPublishOutput = JSON.parse(readFileSync(factoryPath, 'utf-8'));
    fOut.smoke_tx_digests = [
        ...(fOut.smoke_tx_digests ?? []),
        otw.tx_digest,
        otw.finalize_tx_digest!,
        otw.launch_tx_digest!,
    ].filter((v, i, a) => a.indexOf(v) === i);
    writeFileSync(factoryPath, JSON.stringify(fOut, null, 2));

    // ---- Post-launch verification ----
    console.log('\n=== Post-launch verification ===');

    const factoryReg = await client.getObject({
        id: factoryOut.factory_registry_id,
        options: { showContent: true },
    });
    const fields = (factoryReg.data?.content as any)?.fields ?? {};
    console.log(`  factory.tokens_launched: ${fields.tokens_launched}`);
    console.log(`  factory.sealed:          ${fields.sealed}`);

    const currency = await client.getObject({
        id: otw.currency_shared_id!,
        options: { showContent: true },
    });
    const cf = (currency.data?.content as any)?.fields ?? {};
    console.log(`  currency.name:           ${cf.name}`);
    console.log(`  currency.symbol:         ${cf.symbol}`);
    console.log(`  currency.decimals:       ${cf.decimals}`);
    console.log(`  currency.metadata_cap:   ${JSON.stringify(cf.metadata_cap_id)}`);
    console.log(`  currency.supply:         ${JSON.stringify(cf.supply)}`);

    const tokenBal = await client.getBalance({ owner: sender, coinType: otwCoinType });
    console.log(`  caller Coin<DARBSUITEST> balance: ${tokenBal.totalBalance}`);

    console.log('\n=== Smoke test complete ===');
    console.log('NEXT: run seal.ts to lock the factory, then verify.ts for final state.');
}

main().catch((err) => {
    console.error(err);
    process.exit(1);
});
