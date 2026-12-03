#!/usr/bin/env bash
# P2 live: fixed-rate lock on real Aave v3 USDC variable debt (Base Sepolia), Reactive as calculation agent.
#   Deploys KarryrRateAgent on Lasna (address precomputed) and KarryrRateSwap on Base (callback sender = agent),
#   using the v8 kUSD for margin. Kofi (fresh wallet) is the floating payer, the deployer the fixed payer.
#   Swap A: 1,000,000 kUSD notional, fixed 4%, 3 periods of 120 s -> settles each period and matures.
#   Swap B: fixed 50% with thin fixed-side margin -> margin call at settlement 1, unwound at settlement 2.
#   For each settlement: agent's index at the period end vs Aave getReserveNormalizedVariableDebt at the Base block
#   at that time. Writes evidence/deploy-phase9.json and evidence/phase9-rateswap-<time>.json.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . <(tr -d '\r' < ../.env); set +a
K=$DEPLOYER_PRIVATE_KEY; ME=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; L=$LASNA_RPC
SYSTEM=0x8888888888888888888888888888888888888888
PROXY_BASE=0x476F44b11F5C942c58f4c8E3d0300E5710743585
AAVE_POOL=0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27
AAVE_USDC=0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f
KB=$(python -c "import json;print(json.load(open('../evidence/deploy-phase8.json'))['baseSepolia']['kusd'])")
PERIOD=${PERIOD:-120}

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
txk() {
  local key=$1 rpc=$2; shift 2; local out n
  for n in 1 2 3 4; do
    out=$(cast send "$@" --private-key "$key" --rpc-url "$rpc" 2>&1) && break
    echo "$out" | grep -q "nonce too low" || break; sleep 4
  done
  echo "$out" | grep -q '^status *1' || { echo "FAILED: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}
tx() { txk "$K" "$B" "$@"; }
now() { cast block latest -f timestamp --rpc-url "$1"; }
pause() { timeout "$1" tail -f /dev/null || true; }

if [ -n "${RESUME:-}" ]; then
  # Collect evidence for swaps already opened by a previous run (no transactions sent).
  SWAP=$(python -c "import json;print(json.load(open('../evidence/deploy-phase9.json'))['rateSwap']['address'])")
  AGENT=$(python -c "import json;print(json.load(open('../evidence/deploy-phase9.json'))['rateAgent']['address'])")
  OA=$RESUME_OA; CA=$RESUME_CA; OB=$RESUME_OB; CB=$RESUME_CB; KOFI=$RESUME_KOFI
  B0=$(cast receipt "$OA" blockNumber --rpc-url "$B"); L0=$(( $(cast block-number --rpc-url "$L") - ${RESUME_LASNA_BACK:-3000} ))
  SA=$(cast call "$SWAP" "swaps(uint256)((uint128,uint32,uint32,uint16,uint16,uint8,uint64,uint128,uint256,uint128[2],uint16[2]))" 0 --rpc-url "$B")
else
# ---- deploy
LN=$(cast nonce "$ME" --rpc-url "$L"); AGENT=$(cast compute-address "$ME" --nonce "$LN" | awk '{print $NF}')
echo "agent will be at $AGENT (Lasna nonce $LN)"
_o=$(create "$B" src/base/KarryrRateSwap.sol:KarryrRateSwap --value 0.001ether --constructor-args $PROXY_BASE "$AGENT" "$KB" $AAVE_POOL $AAVE_USDC); read -r SWAP SWAPTX <<< "$_o"
echo "rate swap $SWAP ($SWAPTX)"
[ "$(cast nonce "$ME" --rpc-url "$L")" = "$LN" ] || { echo "Lasna nonce moved; abort"; exit 1; }
_o=$(create "$L" src/reactive/KarryrRateAgent.sol:KarryrRateAgent --legacy --gas-price 110gwei --gas-limit 4000000 --constructor-args 84532 $AAVE_POOL $AAVE_USDC "$SWAP"); read -r AADDR AGENTTX <<< "$_o"
[ "${AADDR,,}" = "${AGENT,,}" ] || { echo "agent at $AADDR, expected $AGENT"; exit 1; }
DEP=$(txk "$K" "$L" $SYSTEM "depositTo(address)" "$AGENT" --value 0.5ether --legacy --gas-price 110gwei --gas-limit 200000)
echo "agent $AGENT ($AGENTTX), deposit $DEP"
cat > ../evidence/deploy-phase9.json <<JSON
{"deployer":"$ME","rateSwap":{"address":"$SWAP","deployTx":"$SWAPTX","callbackProxy":"$PROXY_BASE","kusd":"$KB","aavePool":"$AAVE_POOL","usdc":"$AAVE_USDC"},
 "rateAgent":{"address":"$AGENT","deployTx":"$AGENTTX","depositTx":"$DEP"}}
JSON

# wait until the agent has seen at least one Aave USDC index update
END=$((SECONDS + 300))
while [ $SECONDS -lt $END ] && [ "$(cast call "$AGENT" "obsCount()(uint256)" --rpc-url "$L" | awk '{print $1}')" = 0 ]; do pause 10; done
echo "agent observations: $(cast call "$AGENT" "obsCount()(uint256)" --rpc-url "$L" | awk '{print $1}')"

# ---- parties
read -r KOFI KOK <<< "$(cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'],d['private_key'])")"
echo "kofi (floating payer) $KOFI (key in memory only)"
G=$(tx "$KOFI" --value 0.0004ether)
M1=$(tx "$KB" "mint(address,uint256)" "$ME" 1000000000); M2=$(tx "$KB" "mint(address,uint256)" "$KOFI" 1000000000)
A1=$(tx "$KB" "approve(address,uint256)" "$SWAP" 1000000000)
A2=$(txk "$KOK" "$B" "$KB" "approve(address,uint256)" "$SWAP" 1000000000)
# swap A: notional 1,000,000 kUSD, fixed 4%, 3 periods, maintenance 1 kUSD, margins 50 kUSD
OA=$(tx "$SWAP" "open(uint256,uint256,uint256,uint256,uint256,uint256)" 1000000000000 400 "$PERIOD" 3 1000000 50000000); echo "open A $OA"
CA=$(txk "$KOK" "$B" "$SWAP" "accept(uint256,uint256)" 0 50000000); echo "accept A $CA"
# swap B: fixed 50% (far above floating), fixed-side margin 0.35 kUSD, maintenance 0.25 kUSD
OB=$(tx "$SWAP" "open(uint256,uint256,uint256,uint256,uint256,uint256)" 1000000000000 5000 "$PERIOD" 5 250000 350000); echo "open B $OB"
CB=$(txk "$KOK" "$B" "$SWAP" "accept(uint256,uint256)" 1 10000000); echo "accept B $CB"
unset KOK
B0=$(cast receipt "$OA" blockNumber --rpc-url "$B"); L0=$(cast block-number --rpc-url "$L")
SA=$(cast call "$SWAP" "swaps(uint256)((uint128,uint32,uint32,uint16,uint16,uint8,uint64,uint128,uint256,uint128[2],uint16[2]))" 0 --rpc-url "$B")
echo "swap A: $SA"

fi
st() { cast call "$SWAP" "swaps(uint256)((uint128,uint32,uint32,uint16,uint16,uint8,uint64,uint128,uint256,uint128[2],uint16[2]))" "$1" --rpc-url "$B" | python -c "
import sys,re;t=re.sub(r'\[[^\]]*e[^\]]*\]','',sys.stdin.read());n=re.findall(r'\d+',t);print(n[5])"; }
END=$((SECONDS + 900))
while [ $SECONDS -lt $END ]; do
  a=$(st 0); b=$(st 1); echo "base t=$(now "$B") swapA status=$a swapB status=$b"
  [ "$a" -ge 3 ] && [ "$b" -ge 3 ] && break
  pause 20
done

# ---- evidence: Base events (eth_getLogs 200-block chunks) + Lasna agent events
basel() { # topic0
  local head s e; head=$(cast block-number --rpc-url "$B"); s=$B0
  while [ "$s" -le "$head" ]; do
    e=$((s + 199)); [ "$e" -gt "$head" ] && e=$head
    cast logs --from-block "$s" --to-block "$e" --address "$SWAP" "$1" --rpc-url "$B" --json
    echo
    s=$((e + 1))
  done
}
SETT=$(basel "$(cast keccak 'Settled(uint256,uint256,uint256,uint256,uint256,int256,uint256)')" | python -c "
import sys,json
out=[]
for line in sys.stdin:
  line=line.strip()
  if not line: continue
  try: L=json.loads(line)
  except Exception: continue
  for l in (L if isinstance(L,list) else []):
    d=l['data'][2:]; w=[int(d[i:i+64],16) for i in range(0,len(d),64)]
    net=w[3]-(1<<256) if w[3]>=1<<255 else w[3]
    out.append(dict(tx=l['transactionHash'],block=int(l['blockNumber'],16),id=int(l['topics'][1],16),k=int(l['topics'][2],16),indexEnd=str(w[0]),floating=str(w[1]),fixed=str(w[2]),netToFixedPayer=str(net),paid=str(w[4])))
print(json.dumps(out))")
OTHER=$( { basel "$(cast keccak 'MarginCall(uint256,uint256,uint256,uint256,uint256)')"; basel "$(cast keccak 'SwapClosed(uint256,uint8,uint256)')"; } | python -c "
import sys,json
out=[]
for line in sys.stdin:
  line=line.strip()
  if not line: continue
  try: L=json.loads(line)
  except Exception: continue
  for l in (L if isinstance(L,list) else []):
    d=l['data'][2:]; w=[int(d[i:i+64],16) for i in range(0,len(d),64)]
    out.append(dict(tx=l['transactionHash'],topic=l['topics'][0][:10],id=int(l['topics'][1],16),data=[str(x) for x in w]))
print(json.dumps(out))")
REQ=$(cast logs --from-block "$L0" --to-block latest --address "$AGENT" "$(cast keccak 'SettleRequested(uint256,uint256,uint256,uint256,uint256,uint256,uint8)')" --rpc-url "$L" --json | python -c "
import sys,json
out=[]
for l in json.load(sys.stdin):
  d=l['data'][2:]; w=[int(d[i:i+64],16) for i in range(0,len(d),64)]
  out.append(dict(tx=l['transactionHash'],id=int(l['topics'][1],16),k=int(l['topics'][2],16),periodEnd=w[0],indexEnd=str(w[1]),floating=str(w[2]),fixed=str(w[3]),attempt=w[4]))
print(json.dumps(out))")
# agent index vs Aave on-chain at the Base block at each period end
CMP=$(python - "$REQ" <<PY
import json,subprocess,sys
reqs=json.loads(sys.argv[1]); out=[]
for r in reqs:
    if r['attempt']!=1: continue
    # last Base block with timestamp <= periodEnd (binary search from the swaps' first block; history before it is pruned)
    lo,hi=$B0,int(subprocess.check_output(['cast','block-number','--rpc-url','$B'],text=True))
    tsof=lambda n:int(subprocess.check_output(['cast','block',str(n),'-f','timestamp','--rpc-url','$B'],text=True))
    while lo<hi:
        mid=(lo+hi+1)//2
        if tsof(mid)<=r['periodEnd']: lo=mid
        else: hi=mid-1
    blk=str(lo)
    aave=int(subprocess.check_output(['cast','call','$AAVE_POOL','getReserveNormalizedVariableDebt(address)(uint256)','$AAVE_USDC','--block',blk,'--rpc-url','$B'],text=True).split()[0])
    ts=int(subprocess.check_output(['cast','block',blk,'-f','timestamp','--rpc-url','$B'],text=True).strip())
    a=int(r['indexEnd'])
    out.append(dict(id=r['id'],k=r['k'],periodEnd=r['periodEnd'],baseBlock=int(blk),baseBlockTime=ts,agentIndex=str(a),aaveIndex=str(aave),diff=str(a-aave),relDiff=(a-aave)/aave))
print(json.dumps(out))
PY
)
echo "settled: $SETT"; echo "margin/close: $OTHER"; echo "agent vs aave: $CMP"
KME=$(cast call "$KB" "balanceOf(address)(uint256)" "$ME" --rpc-url "$B" | awk '{print $1}')
KKO=$(cast call "$KB" "balanceOf(address)(uint256)" "$KOFI" --rpc-url "$B" | awk '{print $1}')
KSW=$(cast call "$KB" "balanceOf(address)(uint256)" "$SWAP" --rpc-url "$B" | awk '{print $1}')
T=$(now "$B")
cat > ../evidence/phase9-rateswap-$T.json <<JSON
{"scenario":"p2-fixed-rate-lock-aave-usdc","period":$PERIOD,"rateSwap":"$SWAP","rateAgent":"$AGENT","fixedPayer":"$ME","floatingPayer":"$KOFI",
 "txs":{"openA":"$OA","acceptA":"$CA","openB":"$OB","acceptB":"$CB"},
 "swapAAtStart":"$SA",
 "settled":$SETT,"marginCallsAndClosures":$OTHER,"agentSettleRequests":$REQ,"agentIndexVsAave":$CMP,
 "finalBalances":{"swapContractKusd":"$KSW","fixedPayerKusd":"$KME","floatingPayerKusd":"$KKO"}}
JSON
echo "wrote evidence/phase9-rateswap-$T.json"
