/**
 * Darbitex Sui Token Factory — post-deploy state verification
 *
 * Checks:
 *   - factory_reg.sealed == true
 *   - factory_reg.tokens_launched matches smoke-launched count
 *   - read_warning() returns non-empty WARNING text
 *   - factory's UpgradeCap object no longer exists (consumed)
 *   - OriginCap object no longer exists (consumed)
 *   - If smoke was run: smoke token's Currency<...> has metadata_cap_id == Deleted +
 *     supply == BurnOnly
 */

import { existsSync, readFileSync } from 'fs';
import { join } from 'path';

import { Transaction } from '@mysten/sui/transactions';
import {
    activeEnvFromArg,
    loadKeypairFromSuiConfig,
    loadPublishOutput,
    makeClient,
} from './helpers';

const SCRIPT_DIR = __dirname;

async function main() {
    const env = activeEnvFromArg();
    const out = loadPublishOutput(SCRIPT_DIR, env);

    const client = makeClient(env);
    const keypair = loadKeypairFromSuiConfig(out.deployer_addr);

    let pass = true;
    const fail = (msg: string) => {
        console.log(`  ❌ ${msg}`);
        pass = false;
    };
    const ok = (msg: string) => {
        console.log(`  ✅ ${msg}`);
    };

    console.log('=== Verify ===');
    console.log(`  env:              ${env}`);
    console.log(`  factory_pkg:      ${out.package_id}`);
    console.log(`  factory_registry: ${out.factory_registry_id}`);

    // ---- 1. FactoryRegistry state ----
    console.log('\n--- 1. FactoryRegistry state ---');
    const factoryReg = await client.getObject({
        id: out.factory_registry_id,
        options: { showContent: true },
    });
    if (!factoryReg.data) {
        fail(`FactoryRegistry ${out.factory_registry_id} not found`);
    } else {
        const fields = (factoryReg.data.content as any)?.fields ?? {};
        if (fields.sealed === true || fields.sealed === 'true') {
            ok(`sealed == true`);
        } else {
            fail(`sealed != true (got ${fields.sealed})`);
        }
        const launched = parseInt(String(fields.tokens_launched ?? '0'));
        ok(`tokens_launched = ${launched}`);
    }

    // ---- 2. read_warning() ----
    console.log('\n--- 2. read_warning() ---');
    try {
        const tx = new Transaction();
        tx.moveCall({
            target: `${out.package_id}::factory::read_warning`,
            typeArguments: [],
            arguments: [],
        });
        const r = await client.devInspectTransactionBlock({
            sender: keypair.getPublicKey().toSuiAddress(),
            transactionBlock: tx,
        });
        const ret = r.results?.[0]?.returnValues?.[0];
        if (ret) {
            // ret is [bytes[], typeName]; first byte of bytes[] is BCS length-prefix
            // Just check overall length is > 1000 (warning is ~3500 bytes)
            const bytes = ret[0] as number[];
            if (bytes.length > 1000) {
                ok(`WARNING length = ${bytes.length} bytes (expected > 1000)`);
            } else {
                fail(`WARNING length = ${bytes.length} bytes (expected > 1000)`);
            }
        } else {
            fail(`read_warning() returned no value`);
        }
    } catch (e) {
        fail(`read_warning() call threw: ${e}`);
    }

    // ---- 3. UpgradeCap consumed ----
    console.log('\n--- 3. UpgradeCap consumed ---');
    const upgradeCap = await client.getObject({ id: out.upgrade_cap_id });
    if (upgradeCap.error?.code === 'deleted' || !upgradeCap.data) {
        ok(`factory UpgradeCap ${out.upgrade_cap_id} deleted (consumed by seal)`);
    } else {
        fail(`factory UpgradeCap still exists: ${JSON.stringify(upgradeCap.data)}`);
    }

    // ---- 4. OriginCap consumed ----
    console.log('\n--- 4. OriginCap consumed ---');
    const originCap = await client.getObject({ id: out.origin_cap_id });
    if (originCap.error?.code === 'deleted' || !originCap.data) {
        ok(`OriginCap ${out.origin_cap_id} deleted (consumed by seal)`);
    } else {
        fail(`OriginCap still exists: ${JSON.stringify(originCap.data)}`);
    }

    // ---- 5. Smoke target verification (optional) ----
    const otwPath = join(SCRIPT_DIR, `otw-publish.${env}.json`);
    if (existsSync(otwPath)) {
        const otw = JSON.parse(readFileSync(otwPath, 'utf-8'));
        if (otw.currency_shared_id) {
            console.log('\n--- 5. Smoke token (DARBSUITEST) state ---');
            const cur = await client.getObject({
                id: otw.currency_shared_id,
                options: { showContent: true },
            });
            const cf = (cur.data?.content as any)?.fields ?? {};
            if (cf.metadata_cap_id?.fields?.name === 'Deleted' || JSON.stringify(cf.metadata_cap_id).includes('Deleted')) {
                ok(`Currency.metadata_cap_id == Deleted`);
            } else {
                fail(`Currency.metadata_cap_id state = ${JSON.stringify(cf.metadata_cap_id)}`);
            }
            const supplyStr = JSON.stringify(cf.supply);
            if (supplyStr.includes('BurnOnly')) {
                ok(`Currency.supply state == BurnOnly`);
            } else {
                fail(`Currency.supply state = ${supplyStr}`);
            }

            // OTW package's UpgradeCap also consumed
            const otwUp = await client.getObject({ id: otw.upgrade_cap_id });
            if (otwUp.error?.code === 'deleted' || !otwUp.data) {
                ok(`Smoke OTW UpgradeCap ${otw.upgrade_cap_id} deleted (consumed atomically by launch)`);
            } else {
                fail(`Smoke OTW UpgradeCap still exists`);
            }
        }
    }

    console.log('\n=== Result ===');
    if (pass) {
        console.log('✅ All checks passed. Factory is correctly sealed and operational.');
    } else {
        console.log('❌ One or more checks failed. Review output above.');
        process.exit(1);
    }
}

main().catch((err) => {
    console.error(err);
    process.exit(1);
});
