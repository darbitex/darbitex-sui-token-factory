import { Transaction } from '@mysten/sui/transactions';
import { SuiClient, getFullnodeUrl } from '@mysten/sui/client';
import { bcs } from '@mysten/sui/bcs';

const PKG = '0x7f2df9ebf484156c1552845b56248057f460e0738182257a50e7e93bdc852476';
const UCAP = '0x7724c5bea8a8970edb4f569ceb0da33dd8ddd1cd19df87ccec9829de49d3e935';
const ADDR = '0x6915bc38bccd03a6295e9737143e4ef3318bcdc75be80a3114f317633bdd3304';

const client = new SuiClient({ url: getFullnodeUrl('testnet') });

async function main() {
    // Check: package::upgrade_package returns ID; need to inspect
    const tx = new Transaction();
    const ret = tx.moveCall({
        target: '0x2::package::upgrade_package',
        arguments: [tx.object(UCAP)],
    });
    // Cannot read PTB return value directly; instead, query the UpgradeCap content
    const obj = await client.getObject({ id: UCAP, options: { showContent: true } });
    const fields = (obj.data?.content as any)?.fields ?? {};
    console.log('UpgradeCap.package field:', fields.package);
    console.log('Compare to factory pkg:    ', PKG);
    console.log('Equal?', fields.package === PKG);

    // Now also check if the published bytecode's @darbitex_sui_token_factory address
    // got correctly substituted. Disassemble factory module to see.
    const pkgObj = await client.getObject({
        id: PKG,
        options: { showBcs: true },
    });
    const bcsRaw = (pkgObj.data?.bcs as any);
    if (bcsRaw?.dataType === 'package') {
        const modules = bcsRaw.moduleMap || bcsRaw.modules || {};
        const factoryBytes = modules.factory;
        if (factoryBytes) {
            // base64 decode and search
            const buf = Buffer.from(factoryBytes, 'base64');
            const hex = buf.toString('hex');
            const pkgNoPrefix = PKG.slice(2).toLowerCase();
            const zeroAddr = '0000000000000000000000000000000000000000000000000000000000000000';
            console.log('factory.mv bytecode:');
            console.log(`  size: ${buf.length} bytes`);
            console.log(`  contains pkg addr ${pkgNoPrefix}: ${hex.includes(pkgNoPrefix)}`);
            console.log(`  count of ${pkgNoPrefix}:           ${hex.split(pkgNoPrefix).length - 1}`);
            console.log(`  count of all-zero addr:        ${hex.split(zeroAddr).length - 1}`);
        } else {
            console.log('No factory module found in package modules');
            console.log('moduleMap keys:', Object.keys(modules));
        }
    }
}

main().catch(console.error);
