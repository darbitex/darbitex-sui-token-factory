/**
 * Shared helpers for darbitex-sui-token-factory deploy scripts.
 *
 * Loads:
 *   - Sui keypair from ~/.sui/sui_config/sui.keystore matching active address
 *   - publish-output.<env>.json from previous publish.sh run
 *   - D mainnet/testnet pkg + registry IDs (hard-coded from D's Published.toml)
 */

import { existsSync, readFileSync } from 'fs';
import { homedir } from 'os';
import { join } from 'path';

import { SuiClient, getFullnodeUrl } from '@mysten/sui/client';
import { Ed25519Keypair } from '@mysten/sui/keypairs/ed25519';
import { decodeSuiPrivateKey } from '@mysten/sui/cryptography';
import { fromBase64 } from '@mysten/sui/utils';

export type SuiEnv = 'mainnet' | 'testnet';

export const COIN_REGISTRY_OBJECT =
    '0x000000000000000000000000000000000000000000000000000000000000000c';

export interface DEnvIds {
    package_id: string;
    registry_id: string;
}

// D Published.toml — mainnet and testnet (sealed)
export const D_IDS: Record<SuiEnv, DEnvIds> = {
    mainnet: {
        package_id: '0x898d83f0e128eb2024e435bc9da116d78f47c631e74096e505f5c86f8910b0d7',
        registry_id: '0x22992b14865add7112b62f6d1e0e5194d8495c701f82e1d907148dfb53b9fc82',
    },
    testnet: {
        package_id: '0x23aab1cb5867c6ba6665a5cf2a84a9bfec8ae76234e3c086aaddafa30b2a0d6d',
        registry_id: '0x84128cc724eb90a7dc0d51b9aa394b95089a2e941b83634f35ff9309632fa322',
    },
};

export interface FactoryPublishOutput {
    env: SuiEnv;
    tx_digest: string;
    package_id: string;
    factory_registry_id: string;
    origin_cap_id: string;
    upgrade_cap_id: string;
    deployer_addr: string;
    published_at_epoch?: string;
    seal_tx_digest?: string;
    sealed_at_ms?: number;
    smoke_tx_digests?: string[];
}

export function loadPublishOutput(scriptDir: string, env: SuiEnv): FactoryPublishOutput {
    const path = join(scriptDir, `publish-output.${env}.json`);
    if (!existsSync(path)) {
        throw new Error(`publish-output.${env}.json not found at ${path}. Run ./publish.sh first.`);
    }
    return JSON.parse(readFileSync(path, 'utf-8'));
}

export function loadKeypairFromSuiConfig(expectedAddr: string): Ed25519Keypair {
    const keystorePath = join(homedir(), '.sui', 'sui_config', 'sui.keystore');
    if (!existsSync(keystorePath)) {
        throw new Error(`Sui keystore not found at ${keystorePath}`);
    }
    const keys: string[] = JSON.parse(readFileSync(keystorePath, 'utf-8'));
    for (const encoded of keys) {
        let kp: Ed25519Keypair;
        try {
            if (encoded.startsWith('suiprivkey')) {
                const { schema, secretKey } = decodeSuiPrivateKey(encoded);
                if (schema !== 'ED25519') continue;
                kp = Ed25519Keypair.fromSecretKey(secretKey);
            } else {
                const raw = fromBase64(encoded);
                if (raw.length !== 33) continue;
                if (raw[0] !== 0x00) continue;
                kp = Ed25519Keypair.fromSecretKey(raw.slice(1));
            }
        } catch {
            continue;
        }
        if (kp.getPublicKey().toSuiAddress() === expectedAddr) {
            return kp;
        }
    }
    throw new Error(
        `No ED25519 keypair in ${keystorePath} matches active address ${expectedAddr}`
    );
}

export function makeClient(env: SuiEnv): SuiClient {
    return new SuiClient({ url: getFullnodeUrl(env) });
}

export function activeEnvFromArg(): SuiEnv {
    const arg = process.env.SUI_NETWORK || process.argv[2];
    if (arg === 'mainnet' || arg === 'testnet') return arg;
    throw new Error(
        'Specify env via SUI_NETWORK env var or first CLI arg (mainnet|testnet)'
    );
}
