#!/usr/bin/env bash
# Darbitex Sui Token Factory — publish factory package
#
# Publishes factory to active env (testnet|mainnet). Extracts created object IDs
# (FactoryRegistry, OriginCap, UpgradeCap) and writes publish-output.<env>.json
# for downstream scripts (smoke.ts, seal.ts, verify.ts).
#
# DOES NOT SEAL. Run smoke.ts to validate end-to-end, then seal.ts.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$(dirname "$SCRIPT_DIR")"

ACTIVE_ENV=$(sui client active-env 2>/dev/null)
# Resolve env to canonical name (mainnet|testnet) for output filename and downstream scripts.
# Some users have env aliased as `0` for mainnet (default Sui CLI install).
case "$ACTIVE_ENV" in
    mainnet|testnet)
        CANONICAL_ENV="$ACTIVE_ENV"
        ;;
    0)
        # Sui CLI default alias for mainnet
        CANONICAL_ENV="mainnet"
        echo "NOTE: active env '0' interpreted as mainnet (default CLI alias)."
        ;;
    *)
        echo "ERROR: sui client active-env is '$ACTIVE_ENV', expected 'mainnet'/'testnet'/'0'"
        echo "Run: sui client switch --env mainnet|testnet"
        exit 1
        ;;
esac

ACTIVE_ADDR=$(sui client active-address)
OUTPUT_FILE="$SCRIPT_DIR/publish-output.${CANONICAL_ENV}.json"

if [ -f "$OUTPUT_FILE" ] && [ -s "$OUTPUT_FILE" ]; then
    echo "WARNING: $OUTPUT_FILE already exists. A previous publish has been recorded."
    echo "  Existing content:"
    cat "$OUTPUT_FILE"
    echo
    read -p "Overwrite and publish a NEW factory? (y/N) " -n 1 -r
    echo
    [[ ! $REPLY =~ ^[Yy]$ ]] && exit 1
fi

echo "=== Pre-flight ==="
echo "  Active env:  $ACTIVE_ENV"
echo "  Active addr: $ACTIVE_ADDR"
sui client gas | head -10

echo
echo "=== sui move build (sanity) ==="
(cd "$PKG_DIR" && sui move build 2>&1 | tail -5)

echo
echo "=== sui move test (sanity) ==="
(cd "$PKG_DIR" && sui move test 2>&1 | grep -E "Test result|FAIL")

echo
read -p "Proceed with publish to $ACTIVE_ENV from $ACTIVE_ADDR? (y/N) " -n 1 -r
echo
[[ ! $REPLY =~ ^[Yy]$ ]] && exit 1

echo
echo "=== Publishing... ==="
RAW_FILE="$SCRIPT_DIR/publish-raw.${CANONICAL_ENV}.json"
(cd "$PKG_DIR" && sui client publish --gas-budget 200000000 --skip-dependency-verification --json) | tee "$RAW_FILE"

if [ ! -s "$RAW_FILE" ]; then
    echo "ERROR: publish output is empty"
    exit 1
fi

echo
echo "=== Extracting object IDs ==="

python3 - <<PY
import json
import sys

with open("$RAW_FILE") as f:
    data = json.load(f)

effects = data.get("effects", {})
status = effects.get("status", {})
if status.get("status") != "success":
    print(f"ERROR: publish status = {status}")
    sys.exit(1)

tx_digest = data.get("digest")
print(f"  tx_digest: {tx_digest}")

package_id = None
factory_reg_id = None
origin_cap_id = None
upgrade_cap_id = None

for change in data.get("objectChanges", []):
    ctype = change.get("type")
    if ctype == "published":
        package_id = change.get("packageId")
    elif ctype == "created":
        obj_type = change.get("objectType", "")
        obj_id = change.get("objectId")
        if obj_type.endswith("::factory::FactoryRegistry"):
            factory_reg_id = obj_id
        elif obj_type.endswith("::factory::OriginCap"):
            origin_cap_id = obj_id
        elif obj_type == "0x2::package::UpgradeCap":
            upgrade_cap_id = obj_id

out = {
    "env": "$CANONICAL_ENV",
    "tx_digest": tx_digest,
    "package_id": package_id,
    "factory_registry_id": factory_reg_id,
    "origin_cap_id": origin_cap_id,
    "upgrade_cap_id": upgrade_cap_id,
    "deployer_addr": "$ACTIVE_ADDR",
    "published_at_epoch": effects.get("executedEpoch"),
}

missing = [k for k, v in out.items() if v is None and k != "published_at_epoch"]
if missing:
    print(f"ERROR: missing IDs in output: {missing}")
    print(f"Inspect raw output at $RAW_FILE")
    sys.exit(2)

with open("$OUTPUT_FILE", "w") as f:
    json.dump(out, f, indent=2)

print(f"  package_id:          {package_id}")
print(f"  factory_registry_id: {factory_reg_id}")
print(f"  origin_cap_id:       {origin_cap_id}")
print(f"  upgrade_cap_id:      {upgrade_cap_id}")
print()
print(f"Wrote $OUTPUT_FILE")
PY

echo
echo "=== DONE — Factory published ==="
echo
echo "Package state: UNSEALED. is_sealed() == false."
echo
echo "NEXT STEPS:"
echo "  1. (optional smoke) cd $SCRIPT_DIR && npm install && npx ts-node smoke.ts"
echo "  2. (seal)            npx ts-node seal.ts"
echo "  3. (verify)          npx ts-node verify.ts"
echo
echo "DO NOT invite users to interact until seal.ts confirms sealed=true on factory."
