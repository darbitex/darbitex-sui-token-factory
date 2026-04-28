/**
 * Darbitex Sui Token Factory — seal factory (consume OriginCap + UpgradeCap atomically)
 *
 * Single PTB call:
 *   factory::seal(origin_cap, &mut factory_reg, factory_upgrade_cap, ctx)
 *
 * After success:
 *   - Factory bytecode permanently immutable via package::make_immutable
 *   - factory_reg.sealed = true
 *   - OriginCap deleted
 *   - UpgradeCap consumed
 *   - Subsequent factory::launch<T> aborts with E_FACTORY_SEALED
 *
 * Reads publish-output.<env>.json. Appends seal_tx_digest + sealed_at_ms.
 */

import { readFileSync, writeFileSync } from 'fs';
import { join } from 'path';

import { Transaction } from '@mysten/sui/transactions';
import {
    activeEnvFromArg,
    FactoryPublishOutput,
    loadKeypairFromSuiConfig,
    loadPublishOutput,
    makeClient,
} from './helpers';

const SCRIPT_DIR = __dirname;

async function main() {
    const env = activeEnvFromArg();
    const out = loadPublishOutput(SCRIPT_DIR, env);

    if (out.seal_tx_digest) {
        console.log(`Already sealed at tx ${out.seal_tx_digest}. Exiting.`);
        return;
    }

    const client = makeClient(env);
    const keypair = loadKeypairFromSuiConfig(out.deployer_addr);
    const sender = keypair.getPublicKey().toSuiAddress();

    console.log('=== Seal factory ===');
    console.log(`  env:                 ${env}`);
    console.log(`  signer:              ${sender}`);
    console.log(`  factory_pkg:         ${out.package_id}`);
    console.log(`  factory_registry:    ${out.factory_registry_id}`);
    console.log(`  origin_cap:          ${out.origin_cap_id}`);
    console.log(`  upgrade_cap:         ${out.upgrade_cap_id}`);

    const tx = new Transaction();
    tx.moveCall({
        target: `${out.package_id}::factory::seal`,
        typeArguments: [],
        arguments: [
            tx.object(out.origin_cap_id),
            tx.object(out.factory_registry_id),
            tx.object(out.upgrade_cap_id),
        ],
    });
    tx.setGasBudget(50_000_000);

    const r = await client.signAndExecuteTransaction({
        signer: keypair,
        transaction: tx,
        options: { showEffects: true, showEvents: true },
    });
    if (r.effects?.status.status !== 'success') {
        throw new Error(`seal failed: ${JSON.stringify(r.effects?.status)}`);
    }

    out.seal_tx_digest = r.digest;
    out.sealed_at_ms = Date.now();
    writeFileSync(
        join(SCRIPT_DIR, `publish-output.${env}.json`),
        JSON.stringify(out, null, 2),
    );

    console.log(`\n  seal_tx:             ${r.digest}`);
    const ev = (r.events ?? []).find((e) => e.type.endsWith('::factory::FactorySealed'));
    if (ev) {
        console.log(`  FactorySealed event: ${JSON.stringify(ev.parsedJson)}`);
    }

    console.log('\n=== DONE — factory sealed ===');
    console.log('NEXT: run verify.ts to confirm post-seal state.');
}

main().catch((err) => {
    console.error(err);
    process.exit(1);
});
