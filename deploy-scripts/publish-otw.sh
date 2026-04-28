#!/usr/bin/env bash
# Darbitex Sui Token Factory — publish dummy-otw smoke target
#
# Publishes the dummy DARBSUITEST OTW package to the active env.
# Outputs otw-publish.<env>.json for smoke.ts to consume.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OTW_DIR="$SCRIPT_DIR/dummy-otw"

ACTIVE_ENV=$(sui client active-env 2>/dev/null)
case "$ACTIVE_ENV" in
    mainnet|testnet) ;;
    *)
        echo "ERROR: sui client active-env is '$ACTIVE_ENV', expected 'mainnet' or 'testnet'"
        exit 1
        ;;
esac

ACTIVE_ADDR=$(sui client active-address)
OUTPUT_FILE="$SCRIPT_DIR/otw-publish.${ACTIVE_ENV}.json"

if [ -f "$OUTPUT_FILE" ] && [ -s "$OUTPUT_FILE" ]; then
    echo "WARNING: $OUTPUT_FILE already exists. Smoke target was previously published."
    echo "  $(cat "$OUTPUT_FILE")"
    read -p "Publish a NEW dummy OTW? (y/N) " -n 1 -r
    echo
    [[ ! $REPLY =~ ^[Yy]$ ]] && exit 1
fi

echo "=== Pre-flight ==="
echo "  Active env:  $ACTIVE_ENV"
echo "  Active addr: $ACTIVE_ADDR"

echo
echo "=== sui move build dummy-otw (sanity) ==="
(cd "$OTW_DIR" && sui move build 2>&1 | tail -5)

echo
read -p "Proceed with dummy-otw publish to $ACTIVE_ENV? (y/N) " -n 1 -r
echo
[[ ! $REPLY =~ ^[Yy]$ ]] && exit 1

echo
echo "=== Publishing dummy-otw... ==="
RAW_FILE="$SCRIPT_DIR/otw-publish-raw.${ACTIVE_ENV}.json"
(cd "$OTW_DIR" && sui client publish --gas-budget 200000000 --skip-dependency-verification --json) | tee "$RAW_FILE"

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

otw_package_id = None
treasury_cap_id = None
metadata_cap_id = None
upgrade_cap_id = None
currency_receiving = None  # {objectId, version, digest} for Currency<DARBSUITEST>

for change in data.get("objectChanges", []):
    ctype = change.get("type")
    if ctype == "published":
        otw_package_id = change.get("packageId")
    elif ctype == "created":
        obj_type = change.get("objectType", "")
        obj_id = change.get("objectId")
        version = change.get("version")
        digest = change.get("digest")
        if "TreasuryCap<" in obj_type and "::DARBSUITEST::DARBSUITEST>" in obj_type:
            treasury_cap_id = obj_id
        elif "MetadataCap<" in obj_type and "::DARBSUITEST::DARBSUITEST>" in obj_type:
            metadata_cap_id = obj_id
        elif obj_type == "0x2::package::UpgradeCap":
            upgrade_cap_id = obj_id
        elif "Currency<" in obj_type and "::DARBSUITEST::DARBSUITEST>" in obj_type:
            currency_receiving = {
                "objectId": obj_id,
                "version": str(version),
                "digest": digest,
            }

out = {
    "env": "$ACTIVE_ENV",
    "tx_digest": tx_digest,
    "otw_package_id": otw_package_id,
    "treasury_cap_id": treasury_cap_id,
    "metadata_cap_id": metadata_cap_id,
    "upgrade_cap_id": upgrade_cap_id,
    "currency_receiving": currency_receiving,
    "deployer_addr": "$ACTIVE_ADDR",
}

missing = [k for k, v in out.items() if v is None]
if missing:
    print(f"ERROR: missing IDs: {missing}")
    print(f"Raw output at $RAW_FILE")
    sys.exit(2)

with open("$OUTPUT_FILE", "w") as f:
    json.dump(out, f, indent=2)

print(f"  otw_package_id:      {otw_package_id}")
print(f"  treasury_cap_id:     {treasury_cap_id}")
print(f"  metadata_cap_id:     {metadata_cap_id}")
print(f"  upgrade_cap_id:      {upgrade_cap_id}")
print(f"  currency_receiving:  {currency_receiving}")
print()
print(f"Wrote $OUTPUT_FILE")
PY

echo
echo "=== DONE — dummy OTW published ==="
echo
echo "NEXT: run smoke.ts to call finalize_registration + factory.launch on this OTW"
echo "  cd $SCRIPT_DIR"
echo "  npm install     # first time only"
echo "  npx ts-node smoke.ts"
