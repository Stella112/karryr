#!/usr/bin/env bash
# KARRYR Guard on an asset stack deployed by deploy-asset.sh (its Payouts must have setGate, i.e. built after the Guard
# commit). Deploys: KarryrDrillVault on Base (deliberately vulnerable, seeded with DRILL_KUSD), KarryrGuardGate on Base
# and Unichain (callback sender = the precomputed Guard), Payout.setGate on both chains, then KarryrGuard on Lasna
# (funded with GUARD_DEPOSIT). Adds a "guard" section to the asset's evidence JSON. Keys and RPCs from .env only.
# Usage: ASSET_JSON=deploy-asset-kgoog.json script/deploy-guard.sh
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . <(tr -d '\r' < ../.env); set +a
K=$DEPLOYER_PRIVATE_KEY; A=$DEPLOYER_ADDRESS
BASE=84532; UNI=1301
PROXY_BASE=0x476F44b11F5C942c58f4c8E3d0300E5710743585
PROXY_UNI=0x775c9B990ADe401060B78D0e98684eEf8d2466C1
SYSTEM=0x8888888888888888888888888888888888888888
J=../evidence/${ASSET_JSON:?set ASSET_JSON}
DRILL_KUSD=${DRILL_KUSD:-5000000000} # 5,000 kUSD (6 dp)

create() { # rpc contract args... → "address txhash"
  local rpc=$1 c=$2; shift 2
  local out n
  for n in 1 2 3 4; do
    out=$(forge create "$c" --rpc-url "$rpc" --private-key "$K" --broadcast --json "$@" 2>&1) && break
    echo "$out" | grep -qiE "nonce too low|HTTP request failed|error sending request|timed out|connection|stream error|502|503|429" || break; sleep 6
  done
  local addr tx
  addr=$(echo "$out" | grep -o '"deployedTo": *"0x[0-9a-fA-F]\{40\}"' | grep -o '0x[0-9a-fA-F]\{40\}' | head -1)
  tx=$(echo "$out" | grep -o '"transactionHash": *"0x[0-9a-fA-F]\{64\}"' | grep -o '0x[0-9a-fA-F]\{64\}' | head -1)
  [ -n "$addr" ] && [ -n "$tx" ] || { echo "create failed for $c: $out" >&2; exit 1; }
  echo "$addr $tx"
}
send() {
  local out n
  for n in 1 2 3 4; do
    out=$(cast send "$@" --private-key "$K" 2>&1) && break
    echo "$out" | grep -qiE "nonce too low|HTTP request failed|error sending request|timed out|connection|stream error|502|503|429" || break; sleep 6
  done
  echo "$out" | grep -q '^status *1' || { echo "send failed: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}
g() { python -c "import json,sys;d=json.load(open('$J'));print(d$1)"; }

BK=$(g "['baseSepolia']['kusd']"); BP=$(g "['baseSepolia']['payout']")
UK=$(g "['unichainSepolia']['kusd']"); UP=$(g "['unichainSepolia']['payout']")
B=$BASE_SEPOLIA_RPC; U=$UNICHAIN_SEPOLIA_RPC; L=$LASNA_RPC

LN=$(cast nonce "$A" --rpc-url "$L")
G=$(cast compute-address "$A" --nonce "$LN" | awk '{print $NF}')
echo "Guard will be at $G (Lasna nonce $LN)"

_o=$(create "$B" src/base/KarryrDrillVault.sol:KarryrDrillVault --constructor-args "$BK"); read -r DRILL DRILLTX <<< "$_o"
DMINT=$(send "$BK" "mint(address,uint256)" "$DRILL" "$DRILL_KUSD" --rpc-url "$B")
echo "drill vault $DRILL"
_o=$(create "$B" src/shared/KarryrGuardGate.sol:KarryrGuardGate --value 0.001ether --constructor-args $PROXY_BASE "$G"); read -r GA GATX <<< "$_o"
_o=$(create "$U" src/shared/KarryrGuardGate.sol:KarryrGuardGate --value 0.0003ether --constructor-args $PROXY_UNI "$G"); read -r GB GBTX <<< "$_o"
SGA=$(send "$BP" "setGate(address)" "$GA" --rpc-url "$B")
SGB=$(send "$UP" "setGate(address)" "$GB" --rpc-url "$U")
echo "gates base $GA uni $GB"

[ "$(cast nonce "$A" --rpc-url "$L")" = "$LN" ] || { echo "Lasna nonce moved; abort"; exit 1; }
_o=$(create "$L" src/reactive/KarryrGuard.sol:KarryrGuard --legacy --gas-price 110gwei --gas-limit 3000000 \
  --constructor-args "($BASE,$BK,$BP,$GA)" "($UNI,$UK,$UP,$GB)" "$DRILL"); read -r GADDR GTX <<< "$_o"
[ "${GADDR,,}" = "${G,,}" ] || { echo "Guard at $GADDR, expected $G"; exit 1; }
GDEP=$(send $SYSTEM "depositTo(address)" "$G" --value ${GUARD_DEPOSIT:-1}ether --legacy --gas-price 110gwei --gas-limit 200000 --rpc-url "$L")
echo "guard $G"

python - "$J" <<PY
import json,sys
p=sys.argv[1]; d=json.load(open(p))
d["guard"]={"guard":"$G","guardDeployTx":"$GTX","guardDepositTx":"$GDEP",
  "gateBase":"$GA","gateBaseDeployTx":"$GATX","gateUni":"$GB","gateUniDeployTx":"$GBTX",
  "payoutSetGateBaseTx":"$SGA","payoutSetGateUniTx":"$SGB",
  "drillVault":"$DRILL","drillVaultDeployTx":"$DRILLTX","drillSeedTx":"$DMINT","drillSeed":"$DRILL_KUSD"}
json.dump(d,open(p,"w"),indent=1)
PY
echo "guard section written to $J"
