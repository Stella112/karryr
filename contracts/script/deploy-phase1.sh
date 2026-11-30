#!/usr/bin/env bash
# Phase 1 deploy: Control/Stock/Bridge on Base + Unichain (callback sender = precomputed Register), then Register on Lasna.
# Writes evidence/deploy-phase1.json. Reads keys/RPCs from .env only.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . <(tr -d '\r' < ../.env); set +a
K=$DEPLOYER_PRIVATE_KEY; A=$DEPLOYER_ADDRESS
BASE=84532; UNI=1301
PROXY_BASE=0x476F44b11F5C942c58f4c8E3d0300E5710743585
PROXY_UNI=0x775c9B990ADe401060B78D0e98684eEf8d2466C1
SYSTEM=0x8888888888888888888888888888888888888888
DELAY=${DELAY:-30}

create() { # rpc contract args... → prints "address txhash"
  local rpc=$1 c=$2; shift 2
  local out; out=$(forge create "$c" --rpc-url "$rpc" --private-key "$K" --broadcast --json "$@")
  local addr tx
  addr=$(echo "$out" | grep -o '"deployedTo": *"0x[0-9a-fA-F]\{40\}"' | grep -o '0x[0-9a-fA-F]\{40\}' | head -1)
  tx=$(echo "$out" | grep -o '"transactionHash": *"0x[0-9a-fA-F]\{64\}"' | grep -o '0x[0-9a-fA-F]\{64\}' | head -1)
  [ -n "$addr" ] && [ -n "$tx" ] || { echo "create failed for $c: $out" >&2; exit 1; }
  echo "$addr $tx"
}
send() {
  local out; out=$(cast send "$@" --private-key "$K")
  echo "$out" | grep -q '^status *1' || { echo "send failed: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}

LN=$(cast nonce "$A" --rpc-url "$LASNA_RPC")
REG=$(cast compute-address "$A" --nonce "$LN" | awk '{print $NF}')
echo "Register will be at $REG (Lasna nonce $LN)"

side() { # rpc proxy peer fund
  local rpc=$1 proxy=$2 peer=$3 fund=$4
  read -r CTRL CTX < <(create "$rpc" src/shared/KarryrControl.sol:KarryrControl --value "$fund" --constructor-args "$proxy" "$REG")
  read -r STK STX < <(create "$rpc" src/shared/KarryrStock.sol:KarryrStock --constructor-args "KARRYR Apple" kAAPL "$CTRL")
  read -r BRG BTX < <(create "$rpc" src/shared/KarryrBridge.sol:KarryrBridge --constructor-args "$STK" "$CTRL" "$peer")
  T1=$(send "$STK" "setBridge(address)" "$BRG" --rpc-url "$rpc")
  T2=$(send "$CTRL" "setTargets(address)" "$BRG" --rpc-url "$rpc")
  echo "{\"control\":\"$CTRL\",\"stock\":\"$STK\",\"bridge\":\"$BRG\",\"txs\":{\"control\":\"$CTX\",\"stock\":\"$STX\",\"bridge\":\"$BTX\",\"setBridge\":\"$T1\",\"setTargets\":\"$T2\"}}"
}

SB=$(side "$BASE_SEPOLIA_RPC" $PROXY_BASE $UNI 0.001ether); echo "base: $SB"
SU=$(side "$UNICHAIN_SEPOLIA_RPC" $PROXY_UNI $BASE 0.0005ether); echo "uni: $SU"
g() { echo "$1" | python -c "import sys,json;print(json.load(sys.stdin)['$2'])"; }

[ "$(cast nonce "$A" --rpc-url "$LASNA_RPC")" = "$LN" ] || { echo "Lasna nonce moved; abort"; exit 1; }
# Lasna public RPC rejects gasLimit*maxFee > 1 lREACT: use legacy gas price explicitly.
read -r RADDR RTX < <(create "$LASNA_RPC" src/reactive/KarryrRegister.sol:KarryrRegister --legacy --gas-price 110gwei --gas-limit 5000000 \
  --constructor-args $BASE "($(g "$SB" stock),$(g "$SB" bridge),$(g "$SB" control))" $UNI "($(g "$SU" stock),$(g "$SU" bridge),$(g "$SU" control))" "$DELAY")
[ "${RADDR,,}" = "${REG,,}" ] || { echo "Register at $RADDR, expected $REG"; exit 1; }
DTX=$(send $SYSTEM "depositTo(address)" "$RADDR" --value 3ether --legacy --gas-price 110gwei --gas-limit 200000 --rpc-url "$LASNA_RPC")

mkdir -p ../evidence
cat > ../evidence/deploy-phase1.json <<JSON
{"deployer":"$A","delaySeconds":$DELAY,
 "lasna":{"register":"$RADDR","deployTx":"$RTX","depositTx":"$DTX"},
 "baseSepolia":$SB,
 "unichainSepolia":$SU}
JSON
echo "written evidence/deploy-phase1.json"
