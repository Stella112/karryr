#!/usr/bin/env bash
# P2 live: cross-chain netting of dividend cash. Deploys KarryrCashNet on Base and Unichain (v8 kUSD, 1,000 kUSD
# float each, callback sender = precomputed KarryrNetAgent) and the agent on Lasna. Then, within one window:
#   Base -> Unichain 150 kUSD (issuer funds a Unichain dividend recipient)
#   Unichain -> Base 100 kUSD (Unichain returns surplus reserve to the issuer on Base)
# Expected: both recipients paid in full; only the net 50 kUSD leaves Unichain's float (Base float +50).
# RESUME=1 skips deploy + requests and only collects evidence. Writes evidence/deploy-phase9-netting.json and
# evidence/phase9-netting-<time>.json.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . <(tr -d '\r' < ../.env); set +a
K=$DEPLOYER_PRIVATE_KEY; ME=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; U=$UNICHAIN_SEPOLIA_RPC; L=$LASNA_RPC
SYSTEM=0x8888888888888888888888888888888888888888
PROXY_BASE=0x476F44b11F5C942c58f4c8E3d0300E5710743585
PROXY_UNI=0x775c9B990ADe401060B78D0e98684eEf8d2466C1
KB=$(python -c "import json;print(json.load(open('../evidence/deploy-phase8.json'))['baseSepolia']['kusd'])")
KU=$(python -c "import json;print(json.load(open('../evidence/deploy-phase8.json'))['unichainSepolia']['kusd'])")
FLOAT=1000000000

create() {
  local rpc=$1 c=$2; shift 2; local out n addr tx
  for n in 1 2 3 4; do
    out=$(forge create "$c" --rpc-url "$rpc" --private-key "$K" --broadcast --json "$@" 2>&1) && break
    echo "$out" | grep -q "nonce too low" || break; sleep 5
  done
  addr=$(echo "$out" | grep -o '"deployedTo": *"0x[0-9a-fA-F]\{40\}"' | grep -o '0x[0-9a-fA-F]\{40\}' | head -1)
  tx=$(echo "$out" | grep -o '"transactionHash": *"0x[0-9a-fA-F]\{64\}"' | grep -o '0x[0-9a-fA-F]\{64\}' | head -1)
  [ -n "$addr" ] && [ -n "$tx" ] || { echo "create failed for $c: $out" >&2; exit 1; }
  echo "$addr $tx"
}
txr() {
  local rpc=$1; shift; local out n
  for n in 1 2 3 4; do
    out=$(cast send "$@" --private-key "$K" --rpc-url "$rpc" 2>&1) && break
    echo "$out" | grep -q "nonce too low" || break; sleep 4
  done
  echo "$out" | grep -q '^status *1' || { echo "FAILED: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}
pause() { timeout "$1" tail -f /dev/null || true; }
fl() { cast call "$1" "float()(uint256)" --rpc-url "$2" | awk '{print $1}'; }
bal() { cast call "$1" "balanceOf(address)(uint256)" "$2" --rpc-url "$3" | awk '{print $1}'; }

if [ -z "${RESUME:-}" ]; then
  LN=$(cast nonce "$ME" --rpc-url "$L"); AGENT=$(cast compute-address "$ME" --nonce "$LN" | awk '{print $NF}')
  echo "agent will be at $AGENT (Lasna nonce $LN)"
  _o=$(create "$B" src/shared/KarryrCashNet.sol:KarryrCashNet --value 0.001ether --constructor-args $PROXY_BASE "$AGENT" "$KB" 1301); read -r NA NATX <<< "$_o"
  _o=$(create "$U" src/shared/KarryrCashNet.sol:KarryrCashNet --value 0.0003ether --constructor-args $PROXY_UNI "$AGENT" "$KU" 84532); read -r NB NBTX <<< "$_o"
  [ "$(cast nonce "$ME" --rpc-url "$L")" = "$LN" ] || { echo "Lasna nonce moved; abort"; exit 1; }
  _o=$(create "$L" src/reactive/KarryrNetAgent.sol:KarryrNetAgent --legacy --gas-price 110gwei --gas-limit 3000000 --constructor-args 84532 "$NA" 1301 "$NB"); read -r AADDR AGTX <<< "$_o"
  [ "${AADDR,,}" = "${AGENT,,}" ] || { echo "agent at $AADDR, expected $AGENT"; exit 1; }
  DEP=$(txr "$L" $SYSTEM "depositTo(address)" "$AGENT" --value 0.3ether --legacy --gas-price 110gwei --gas-limit 200000)
  F1=$(txr "$B" "$KB" "mint(address,uint256)" "$NA" $FLOAT); F2=$(txr "$U" "$KU" "mint(address,uint256)" "$NB" $FLOAT)
  echo "cashNet base $NA, uni $NB, agent $AGENT; floats 1,000 kUSD each"
  cat > ../evidence/deploy-phase9-netting.json <<JSON
{"deployer":"$ME","cashNetBase":{"address":"$NA","deployTx":"$NATX","kusd":"$KB","floatMintTx":"$F1"},
 "cashNetUni":{"address":"$NB","deployTx":"$NBTX","kusd":"$KU","floatMintTx":"$F2"},
 "netAgent":{"address":"$AGENT","deployTx":"$AGTX","depositTx":"$DEP"}}
JSON
  HOLDER=$(cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'])")
  M1=$(txr "$B" "$KB" "mint(address,uint256)" "$ME" 150000000); M2=$(txr "$U" "$KU" "mint(address,uint256)" "$ME" 100000000)
  A1=$(txr "$B" "$KB" "approve(address,uint256)" "$NA" 150000000); A2=$(txr "$U" "$KU" "approve(address,uint256)" "$NB" 100000000)
  FA0=$(fl "$NA" "$B"); FB0=$(fl "$NB" "$U"); IB0=$(bal "$KB" "$ME" "$B")
  R1=$(txr "$B" "$NA" "request(address,uint256)" "$HOLDER" 150000000); echo "Base -> Unichain 150 to $HOLDER: $R1"
  R2=$(txr "$U" "$NB" "request(address,uint256)" "$ME" 100000000); echo "Unichain -> Base 100 to the issuer: $R2"
  echo "{\"holder\":\"$HOLDER\",\"reqBase\":\"$R1\",\"reqUni\":\"$R2\",\"floatBase0\":\"$FA0\",\"floatUni0\":\"$FB0\",\"issuerBase0\":\"$IB0\"}" > ../evidence/.netting-run.json
else
  NA=$(python -c "import json;print(json.load(open('../evidence/deploy-phase9-netting.json'))['cashNetBase']['address'])")
  NB=$(python -c "import json;print(json.load(open('../evidence/deploy-phase9-netting.json'))['cashNetUni']['address'])")
  AGENT=$(python -c "import json;print(json.load(open('../evidence/deploy-phase9-netting.json'))['netAgent']['address'])")
fi
RUN=$(cat ../evidence/.netting-run.json)
g() { echo "$RUN" | python -c "import sys,json;print(json.load(sys.stdin)['$1'])"; }
HOLDER=$(g holder); R1=$(g reqBase); R2=$(g reqUni)

END=$((SECONDS + 600))
while [ $SECONDS -lt $END ]; do
  OPEN=$(cast call "$AGENT" "batchOpen()(bool)" --rpc-url "$L"); BID=$(cast call "$AGENT" "batchId()(uint256)" --rpc-url "$L" | awk '{print $1}')
  echo "lasna batchId=$BID open=$OPEN"
  [ "$BID" -ge 1 ] && [ "$OPEN" = false ] && break
  pause 10
done

NETT=$(cast logs --from-block $(( $(cast block-number --rpc-url "$L") - 5000 )) --to-block latest --address "$AGENT" "$(cast keccak 'Netted(uint256,uint256,uint256,uint256,bool,uint8)')" --rpc-url "$L" --json | python -c "
import sys,json
out=[]
for l in json.load(sys.stdin):
  d=l['data'][2:]; w=[int(d[i:i+64],16) for i in range(0,len(d),64)]
  out.append(dict(tx=l['transactionHash'],batchId=int(l['topics'][1],16),grossAtoB=str(w[0]),grossBtoA=str(w[1]),net=str(w[2]),netFromBase=bool(w[3]),attempt=w[4]))
print(json.dumps(out))")
settled() { # rpc address fromBlock
  local head s e; head=$(cast block-number --rpc-url "$1"); s=$3
  while [ "$s" -le "$head" ]; do
    e=$((s + 199)); [ "$e" -gt "$head" ] && e=$head
    cast logs --from-block "$s" --to-block "$e" --address "$2" "$(cast keccak 'BatchSettled(uint256,uint256,uint256,int256)')" --rpc-url "$1" --json; echo
    s=$((e + 1))
  done | python -c "
import sys,json
out=[]
for line in sys.stdin:
  line=line.strip()
  if not line: continue
  try: L=json.loads(line)
  except Exception: continue
  for l in (L if isinstance(L,list) else []):
    d=l['data'][2:]; w=[int(d[i:i+64],16) for i in range(0,len(d),64)]
    fd=w[2]-(1<<256) if w[2]>=1<<255 else w[2]
    out.append(dict(tx=l['transactionHash'],batchId=int(l['topics'][1],16),outgoingSettled=str(w[0]),incomingPaid=str(w[1]),floatDelta=str(fd)))
print(json.dumps(out))"
}
SB=$(settled "$B" "$NA" "$(cast receipt "$R1" blockNumber --rpc-url "$B")")
SU=$(settled "$U" "$NB" "$(cast receipt "$R2" blockNumber --rpc-url "$U")")
FA1=$(fl "$NA" "$B"); FB1=$(fl "$NB" "$U"); HB=$(bal "$KU" "$HOLDER" "$U"); IB1=$(bal "$KB" "$ME" "$B")
echo "netted: $NETT"; echo "base settled: $SB"; echo "uni settled: $SU"
echo "float base $(g floatBase0) -> $FA1; float uni $(g floatUni0) -> $FB1; holder on Unichain $HB; issuer on Base $(g issuerBase0) -> $IB1"
T=$(cast block latest -f timestamp --rpc-url "$B")
cat > ../evidence/phase9-netting-$T.json <<JSON
{"scenario":"p2-cross-chain-netting","cashNetBase":"$NA","cashNetUni":"$NB","netAgent":"$AGENT","holderOnUnichain":"$HOLDER","issuer":"$ME",
 "requests":{"baseToUni150":"$R1","uniToBase100":"$R2"},
 "netted":$NETT,"baseSettled":$SB,"uniSettled":$SU,
 "floats":{"baseBefore":"$(g floatBase0)","baseAfter":"$FA1","uniBefore":"$(g floatUni0)","uniAfter":"$FB1"},
 "holderReceivedOnUnichain":"$HB","issuerBaseBefore":"$(g issuerBase0)","issuerBaseAfter":"$IB1"}
JSON
echo "wrote evidence/phase9-netting-$T.json"
