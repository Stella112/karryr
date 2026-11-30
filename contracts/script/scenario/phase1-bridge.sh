#!/usr/bin/env bash
# Phase 1 gate: issue on Base (if needed), bridge Base -> Unichain, watch the Register's Invariant during and after transit.
# Usage: phase1-bridge.sh <amountRaw> [issueRaw]
# Writes evidence/phase1-bridge-<unix>.json; every value is read from chain.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
K=$DEPLOYER_PRIVATE_KEY; ME=$DEPLOYER_ADDRESS
J=evidence/deploy-phase1.json
jq_() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(jq_ "['lasna']['register']"); SB=$(jq_ "['baseSepolia']['stock']"); BB=$(jq_ "['baseSepolia']['bridge']")
SU=$(jq_ "['unichainSepolia']['stock']"); BU=$(jq_ "['unichainSepolia']['bridge']"); CU=$(jq_ "['unichainSepolia']['control']")
AMT=$1; ISSUE=${2:-0}
L0=$(cast block-number --rpc-url "$LASNA_RPC"); U0=$(cast block-number --rpc-url "$UNICHAIN_SEPOLIA_RPC")
txf() { awk '/^transactionHash/{print $2}'; }
bts() { cast block "$(cast receipt "$1" blockNumber --rpc-url "$2")" -f timestamp --rpc-url "$2"; }

ISSUE_TX=null
if [ "$ISSUE" != 0 ]; then
  ISSUE_TX=$(cast send "$SB" "issue(address,uint256)" "$ME" "$ISSUE" --private-key "$K" --rpc-url "$BASE_SEPOLIA_RPC" | txf)
  echo "issue tx $ISSUE_TX"; ISSUE_TX="\"$ISSUE_TX\""
  timeout 15 tail -f /dev/null || true
fi

BURN_TX=$(cast send "$BB" "bridge(uint256,uint256,address)" "$AMT" 1301 "$ME" --private-key "$K" --rpc-url "$BASE_SEPOLIA_RPC" | txf)
BURN_TS=$(bts "$BURN_TX" "$BASE_SEPOLIA_RPC")
TID=$(cast receipt "$BURN_TX" --rpc-url "$BASE_SEPOLIA_RPC" --json | python -c "
import sys,json;r=json.load(sys.stdin);t='$(cast keccak 'BridgeBurn(bytes32,address,address,uint256,uint256,uint256,uint256)')'
print([l['topics'][1] for l in r['logs'] if l['topics'][0]==t][0])")
echo "burn tx $BURN_TX ts $BURN_TS transferId $TID"

INV=$(cast keccak "Invariant(uint256,int256,int256,int256,int256,bool)")
MREQ=$(cast keccak "MintRequested(bytes32,bytes32,uint256)")
MINT=$(cast keccak "BridgeMint(bytes32,address,uint256,uint256)")
ACK=$(cast keccak "Ack(bytes32,uint256)")
first() { cast logs --from-block "$2" --to-block latest --address "$3" "$4" ${5:-} --rpc-url "$1" --json 2>/dev/null | python -c "
import sys,json;d=json.load(sys.stdin);print(d[0]['transactionHash'] if d else '')"; }

SAMPLES="["; MREQ_TX=""; MINT_TX=""; ACK_TX=""; END=$((SECONDS+180))
while [ $SECONDS -lt $END ] && [ -z "$ACK_TX" ]; do
  S=$(cast call "$REG" "supply(uint256)(int256)" 84532 --rpc-url "$LASNA_RPC" | awk '{print $1}')
  U=$(cast call "$REG" "supply(uint256)(int256)" 1301 --rpc-url "$LASNA_RPC" | awk '{print $1}')
  T=$(cast call "$REG" "inTransit()(int256)" --rpc-url "$LASNA_RPC" | awk '{print $1}')
  TOT=$(cast call "$REG" "totalIssued()(int256)" --rpc-url "$LASNA_RPC" | awk '{print $1}')
  H=$(cast call "$REG" "invariantHolds()(bool)" --rpc-url "$LASNA_RPC")
  NOW=$(cast block latest -f timestamp --rpc-url "$LASNA_RPC")
  SAMPLES="$SAMPLES{\"lasnaTs\":$NOW,\"supplyBase\":\"$S\",\"supplyUni\":\"$U\",\"inTransit\":\"$T\",\"total\":\"$TOT\",\"holds\":$H},"
  echo "t+$((NOW-BURN_TS))s base=$S uni=$U inTransit=$T total=$TOT holds=$H"
  [ -z "$MREQ_TX" ] && MREQ_TX=$(first "$LASNA_RPC" "$L0" "$REG" "$MREQ" "$TID")
  [ -z "$MINT_TX" ] && MINT_TX=$(first "$UNICHAIN_SEPOLIA_RPC" "$U0" "$BU" "$MINT" "$TID")
  [ -n "$MINT_TX" ] && [ -z "$ACK_TX" ] && ACK_TX=$(first "$UNICHAIN_SEPOLIA_RPC" "$U0" "$CU" "$ACK")
  timeout 4 tail -f /dev/null || true
done
# one more sample after the mint so the post-transit ledger is captured
timeout 6 tail -f /dev/null || true
S=$(cast call "$REG" "supply(uint256)(int256)" 84532 --rpc-url "$LASNA_RPC" | awk '{print $1}')
U=$(cast call "$REG" "supply(uint256)(int256)" 1301 --rpc-url "$LASNA_RPC" | awk '{print $1}')
T=$(cast call "$REG" "inTransit()(int256)" --rpc-url "$LASNA_RPC" | awk '{print $1}')
TOT=$(cast call "$REG" "totalIssued()(int256)" --rpc-url "$LASNA_RPC" | awk '{print $1}')
H=$(cast call "$REG" "invariantHolds()(bool)" --rpc-url "$LASNA_RPC")
NOW=$(cast block latest -f timestamp --rpc-url "$LASNA_RPC")
SAMPLES="$SAMPLES{\"lasnaTs\":$NOW,\"supplyBase\":\"$S\",\"supplyUni\":\"$U\",\"inTransit\":\"$T\",\"total\":\"$TOT\",\"holds\":$H}]"
echo "final base=$S uni=$U inTransit=$T total=$TOT holds=$H"

MREQ_TS=null; MINT_TS=null
[ -n "$MREQ_TX" ] && MREQ_TS=$(bts "$MREQ_TX" "$LASNA_RPC")
[ -n "$MINT_TX" ] && MINT_TS=$(bts "$MINT_TX" "$UNICHAIN_SEPOLIA_RPC")
CHAIN_B=$(cast call "$SB" "rawTotalSupply()(uint256)" --rpc-url "$BASE_SEPOLIA_RPC" | awk '{print $1}')
CHAIN_U=$(cast call "$SU" "rawTotalSupply()(uint256)" --rpc-url "$UNICHAIN_SEPOLIA_RPC" | awk '{print $1}')
INV_LOGS=$(cast logs --from-block "$L0" --to-block latest --address "$REG" "$INV" --rpc-url "$LASNA_RPC" --json | python -c "import sys,json;print(json.dumps([l['transactionHash'] for l in json.load(sys.stdin)]))")
OUT=evidence/phase1-bridge-$BURN_TS.json
q() { [ -n "$1" ] && echo "\"$1\"" || echo null; }
cat > "$OUT" <<JSON
{"scenario":"phase1-bridge","amountRaw":"$AMT","delaySeconds":30,"transferId":"$TID",
 "issueTx":$ISSUE_TX,
 "originBurnTx":"$BURN_TX","originBurnTs":$BURN_TS,
 "reactiveMintRequestTx":$(q "$MREQ_TX"),"reactiveMintRequestTs":$MREQ_TS,
 "callbackMintTx":$(q "$MINT_TX"),"callbackMintTs":$MINT_TS,
 "ackTx":$(q "$ACK_TX"),
 "invariantEventTxs":$INV_LOGS,
 "chainRawSupply":{"base":"$CHAIN_B","uni":"$CHAIN_U"},
 "samples":$SAMPLES}
JSON
echo "wrote $OUT"
