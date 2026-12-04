#!/usr/bin/env bash
# Deploys KarryrAssetRegistry on Base Sepolia (or reuses REGISTRY=0x...) and registers every asset deployment given as
# an evidence JSON (default: deploy-phase12.json as kAAPL, deploy-asset-kmsft.json). Writes evidence/deploy-registry.json.
# Keys and RPCs come from .env only.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . <(tr -d '\r' < ../.env); set +a
K=$DEPLOYER_PRIVATE_KEY
FILES=${FILES:-"deploy-phase12.json deploy-asset-kmsft.json"}
if [ -n "${REGISTRY:-}" ]; then R=$REGISTRY; RT=${REGISTRY_TX:-}; else
  out=$(forge create src/base/KarryrAssetRegistry.sol:KarryrAssetRegistry --rpc-url "$BASE_SEPOLIA_RPC" --private-key "$K" --broadcast --json --constructor-args 84532 1301)
  R=$(echo "$out" | grep -o '"deployedTo": *"0x[0-9a-fA-F]\{40\}"' | grep -o '0x[0-9a-fA-F]\{40\}')
  RT=$(echo "$out" | grep -o '"transactionHash": *"0x[0-9a-fA-F]\{64\}"' | grep -o '0x[0-9a-fA-F]\{64\}')
fi
echo "registry $R"
regs=""
for f in $FILES; do
  ARG=$(python script/report/asset_tuple.py "../evidence/$f" | tr -d '\r\n')
  SYM=$(echo "$ARG" | sed 's/^("\([^"]*\)".*/\1/')
  tx=$(cast send "$R" "register((string,address,address,address,address,address,address,uint64,bool))" "$ARG" --rpc-url "$BASE_SEPOLIA_RPC" --private-key "$K" | awk '/^transactionHash/{print $2}')
  echo "registered $SYM from $f: $tx"
  regs="$regs{\"symbol\":\"$SYM\",\"file\":\"$f\",\"tx\":\"$tx\"},"
done
echo "{\"registry\":\"$R\",\"deployTx\":\"$RT\",\"chain\":84532,\"registered\":[${regs%,}]}" > ../evidence/deploy-registry.json
cast call "$R" "assetCount()(uint256)" --rpc-url "$BASE_SEPOLIA_RPC"
