#!/usr/bin/env bash
# Usage: probe-ping.sh <id> <mode 0=unichain,1=self> <gasLimit> [waitSeconds]
# Fires Ping on Base, then looks for Reacted on Lasna and Pong/SelfPong on the destination.
# Appends one JSON line per run to evidence/probe-runs.jsonl. No values are hardcoded.
set -u
cd "$(dirname "$0")/../.."
set -a; . <(tr -d '\r' < .env); set +a
X=0x022317C3B228e694AdFfFDf57fDBD29E6f4Ac0B2
ID=$1; MODE=$2; GAS=$3; WAIT=${4:-90}
L0=$(cast block-number --rpc-url "$LASNA_RPC"); U0=$(cast block-number --rpc-url "$UNICHAIN_SEPOLIA_RPC")

R=$(cast send $X "ping(uint256,uint256,uint256)" "$ID" "$MODE" "$GAS" --private-key "$DEPLOYER_PRIVATE_KEY" --rpc-url "$BASE_SEPOLIA_RPC" --json)
OTX=$(echo "$R" | python -c "import sys,json;print(json.load(sys.stdin)['transactionHash'])")
OBN=$(echo "$R" | python -c "import sys,json;print(int(json.load(sys.stdin)['blockNumber'],16))")
OTS=$(cast block "$OBN" -f timestamp --rpc-url "$BASE_SEPOLIA_RPC")
echo "origin tx $OTX block $OBN ts $OTS"

topic() { printf '0x%064x' "$1"; }
REACTED=$(cast keccak "Reacted(uint256,uint256,uint256,uint256)")
PONG=$(cast keccak "Pong(uint256,address,uint256)")
SELF=$(cast keccak "SelfPong(uint256,address,address)")
find_log() { # rpc fromBlock topic0 topic1
  cast logs --from-block "$2" --to-block latest --address $X "$3" "$4" --rpc-url "$1" --json 2>/dev/null \
    | python -c "import sys,json;d=json.load(sys.stdin);print(d[0]['transactionHash'],int(d[0]['blockNumber'],16)) if d else print('')"
}
RTX=""; DTX=""; END=$((SECONDS+WAIT))
while [ $SECONDS -lt $END ] && { [ -z "$RTX" ] || [ -z "$DTX" ]; }; do
  [ -z "$RTX" ] && RTX=$(find_log "$LASNA_RPC" "$L0" "$REACTED" "$(topic "$ID")")
  if [ "$MODE" = 0 ]; then
    [ -z "$DTX" ] && DTX=$(find_log "$UNICHAIN_SEPOLIA_RPC" "$U0" "$PONG" "$(topic "$ID")")
  else
    [ -z "$DTX" ] && DTX=$(find_log "$LASNA_RPC" "$L0" "$SELF" "$(topic "$ID")")
  fi
  [ -z "$RTX" ] || [ -z "$DTX" ] && timeout 3 tail -f /dev/null
done
ts() { [ -n "$2" ] && cast block "$(echo "$2" | cut -d' ' -f2)" -f timestamp --rpc-url "$1" || echo null; }
RTS=$(ts "$LASNA_RPC" "$RTX")
if [ "$MODE" = 0 ]; then DTS=$(ts "$UNICHAIN_SEPOLIA_RPC" "$DTX"); else DTS=$(ts "$LASNA_RPC" "$DTX"); fi
q() { [ -n "$1" ] && echo "\"$(echo "$1" | cut -d' ' -f1)\"" || echo null; }
LINE="{\"id\":$ID,\"mode\":$MODE,\"gasLimit\":$GAS,\"originTx\":\"$OTX\",\"originTs\":$OTS,\"reactiveTx\":$(q "$RTX"),\"reactiveTs\":$RTS,\"callbackTx\":$(q "$DTX"),\"callbackTs\":$DTS}"
echo "$LINE" | tee -a evidence/probe-runs.jsonl
