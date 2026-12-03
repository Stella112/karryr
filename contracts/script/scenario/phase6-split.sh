#!/usr/bin/env bash
# Phase 6 gate (KARRYR Sync): live 10-for-1 split.
#   Setup on Base: deployer seeds the demo pool (1000 kAAPL + 100,000 kUSD -> $100), places a sell order and a price
#   alert. Chidi (fresh wallet, a little gas) holds 200 kAAPL: 100 as collateral in KarryrLending, 100 in the
#   NaiveLending CONTROL market, and borrows 4,000 kUSD from each.
#   The issuer declares a 10-for-1 split. KarryrRegister drives prepare (pause) -> commit (multiplier x10, rescale
#   lending price, pool, orders, alerts) -> resume, waiting for every chain's Ack before each next step.
#   Afterwards the naive market liquidates Chidi (tx) and KarryrLending refuses (Healthy).
# Chidi's generated key lives only in this process's memory. Writes evidence/phase6-split-<effectiveTime>.json.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
K=$DEPLOYER_PRIVATE_KEY; ME=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; U=$UNICHAIN_SEPOLIA_RPC; L=$LASNA_RPC
J=evidence/deploy-phase6.json
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); ISS=$(j "['issuer']['address']")
SB=$(j "['baseSepolia']['stock']"); KB=$(j "['baseSepolia']['kusd']"); LB=$(j "['baseSepolia']['lending']"); CBC=$(j "['baseSepolia']['control']")
SU=$(j "['unichainSepolia']['stock']"); CUC=$(j "['unichainSepolia']['control']")
POOL=$(j "['sync']['pool']"); ORD=$(j "['sync']['orders']"); ALR=$(j "['sync']['alerts']"); NAIVE=$(j "['sync']['naiveLendingControlMarket']")
LEAD=${LEAD:-90}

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
cb() { cast call "$@" --rpc-url "$B" | awk '{print $1}'; }
pause() { timeout "$1" tail -f /dev/null || true; }
sstate() { cast call "$REG" "splits(uint256)(uint8,uint8,uint64,uint64,uint64)" "$1" --rpc-url "$L" | head -1; }
# eth_getLogs in chunks (Base: 200-block limit)
chunklogs() { # rpc address topic0 fromBlock chunk
  local head s e; head=$(cast block-number --rpc-url "$1"); s=$4
  while [ "$s" -le "$head" ]; do
    e=$((s + $5 - 1)); [ "$e" -gt "$head" ] && e=$head
    cast logs --from-block "$s" --to-block "$e" --address "$2" "$3" --rpc-url "$1" --json | python -c "
import sys,json
L=json.load(sys.stdin)
for l in (L if isinstance(L,list) else []): print(l['transactionHash'], int(l['blockNumber'],16), l['topics'][1])"
    s=$((e + 1))
  done
}

W=$(cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'],d['private_key'])")
read -r CHIDI CK <<< "$W"; unset W
echo "chidi=$CHIDI (fresh wallet; key in memory only)"
L0=$(cast block-number --rpc-url "$L"); B0=$(cast block-number --rpc-url "$B"); U0=$(cast block-number --rpc-url "$U")

# ---- setup
T_GAS=$(tx "$CHIDI" --value 0.0005ether); echo "gas to chidi $T_GAS"
T_ISS_ME=$(tx "$SB" "issue(address,uint256)" "$ME" 1010000000000000000000); echo "issue 1010 -> deployer $T_ISS_ME"
T_KUSD=$(tx "$KB" "mint(address,uint256)" "$ME" 108000000000); echo "mint 108,000 kUSD -> deployer $T_KUSD"
T_AP1=$(tx "$SB" "approve(address,uint256)" "$POOL" 1000000000000000000000)
T_AP2=$(tx "$KB" "approve(address,uint256)" "$POOL" 100000000000)
T_LIQ=$(tx "$POOL" "addLiquidity(uint256,uint256)" 1000000000000000000000 100000000000); echo "pool liquidity $T_LIQ"
T_AP3=$(tx "$SB" "approve(address,uint256)" "$ORD" 10000000000000000000)
T_ORD=$(tx "$ORD" "place(uint256,uint256)" 10000000000000000000 120000000); echo "order: sell 10 @ \$120 $T_ORD"
T_ALR=$(tx "$ALR" "set(uint256,bool)" 90000000 false); echo "alert: price <= \$90 $T_ALR"
T_ISS_C=$(tx "$SB" "issue(address,uint256)" "$CHIDI" 200000000000000000000); echo "issue 200 -> chidi $T_ISS_C"
C1=$(txk "$CK" "$B" "$SB" "approve(address,uint256)" "$LB" 100000000000000000000)
C2=$(txk "$CK" "$B" "$SB" "approve(address,uint256)" "$NAIVE" 100000000000000000000)
C3=$(txk "$CK" "$B" "$LB" "deposit(uint256)" 100000000000000000000); echo "chidi deposit 100 into KarryrLending $C3"
C4=$(txk "$CK" "$B" "$NAIVE" "deposit(uint256)" 100000000000000000000); echo "chidi deposit 100 into NaiveLending $C4"
C5=$(txk "$CK" "$B" "$LB" "borrow(uint256)" 4000000000); echo "chidi borrow 4000 from KarryrLending $C5"
C6=$(txk "$CK" "$B" "$NAIVE" "borrow(uint256)" 4000000000); echo "chidi borrow 4000 from NaiveLending $C6"
unset CK

snap() {
  echo "{\"poolPrice\":\"$(cb "$POOL" "price()(uint256)")\",\"lendingPrice\":\"$(cb "$LB" "price()(uint256)")\",\
\"baseMultiplier\":\"$(cb "$SB" "multiplier()(uint256)")\",\"uniMultiplier\":\"$(cast call "$SU" "multiplier()(uint256)" --rpc-url "$U" | awk '{print $1}')\",\
\"chidiKarryrCollateralValue\":\"$(cb "$LB" "collateralValue(address)(uint256)" "$CHIDI")\",\"chidiNaiveCollateralValue\":\"$(cb "$NAIVE" "collateralValue(address)(uint256)" "$CHIDI")\",\
\"karryrLiquidatable\":$(cb "$LB" "isLiquidatable(address)(bool)" "$CHIDI"),\"naiveLiquidatable\":$(cb "$NAIVE" "isLiquidatable(address)(bool)" "$CHIDI"),\
\"order0\":\"$(cast call "$ORD" "orders(uint256)(address,uint256,uint256,bool)" 0 --rpc-url "$B" | awk 'NR==2||NR==3{print $1}' | tr '\n' ' ')\",\
\"alert0Threshold\":\"$(cast call "$ALR" "alerts(uint256)(address,uint256,bool,bool)" 0 --rpc-url "$B" | awk 'NR==2{print $1}')\"}"
}
BEFORE=$(snap); echo "before: $BEFORE"

EFF=$(( $(now "$B") + LEAD ))
T_DECL=$(tx "$ISS" "declareSplit(uint256,uint256,uint256)" 10 1 "$EFF")
SID=$(cast receipt "$T_DECL" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
echo "declared split $SID 10-for-1 effective $EFF ($T_DECL). No further transactions until it is done."

END=$((SECONDS + 600)); ST=0; LAST=-1
while [ $SECONDS -lt $END ]; do
  ST=$(sstate "$SID"); [ "$ST" != "$LAST" ] && echo "lasna t=$(now "$L") split state=$ST  base paused=$(cb "$SB" "paused()(bool)") uni paused=$(cast call "$SU" "paused()(bool)" --rpc-url "$U")"; LAST=$ST
  [ "$ST" -ge 6 ] && break
  pause 5
done
[ "$ST" = 6 ] || { echo "split not done (state $ST)" >&2; exit 1; }
AFTER=$(snap); echo "after: $AFTER"

# ---- liquidation attempts
T_APN=$(tx "$KB" "approve(address,uint256)" "$NAIVE" 4000000000)
T_NAIVE_LIQ=$(tx "$NAIVE" "liquidate(address)" "$CHIDI"); echo "NAIVE market liquidated chidi: $T_NAIVE_LIQ"
T_APK=$(tx "$KB" "approve(address,uint256)" "$LB" 4000000000)
KARRYR_LIQ=$(cast call "$LB" "liquidate(address)" "$CHIDI" --from "$ME" --rpc-url "$B" 2>&1 | tail -1 | tr -d '"' || true)
echo "KarryrLending.liquidate(chidi) simulated from deployer: $KARRYR_LIQ"
KARRYR_LIQ_HEALTHY=$(echo "$KARRYR_LIQ" | grep -c "Healthy\|0xda1dae0c" || true)

# ---- every chain acked before resume: Lasna split events + Ack logs on both chains
lj() { cast logs --from-block "$L0" --to-block latest --address "$REG" "$(cast keccak "$1")" --rpc-url "$L" --json; }
STATES=$(lj "SplitState(uint256,uint8)" | python -c "
import sys,json
print(json.dumps([{'tx':l['transactionHash'],'block':int(l['blockNumber'],16),'state':int(l['data'],16)} for l in json.load(sys.stdin) if int(l['topics'][1],16)==$SID]))")
REQS=$(lj "SplitRequested(uint256,bytes32,uint256)" | python -c "
import sys,json
print(json.dumps([{'tx':l['transactionHash'],'block':int(l['blockNumber'],16),'step':int(l['topics'][1],16)&255,'commandId':l['topics'][2],'chainId':int(l['data'],16)} for l in json.load(sys.stdin) if int(l['topics'][1],16)>>8==$SID]))")
MULT=$(lj "MultiplierCommitted(uint256,uint256)" | python -c "
import sys,json
print(json.dumps([{'tx':l['transactionHash'],'multiplier':str(int(l['data'],16))} for l in json.load(sys.stdin)]))")
ACKT=$(cast keccak 'Ack(bytes32,uint256)')
BACKS=$(chunklogs "$B" "$CBC" "$ACKT" "$B0" 200)
UACKS=$(chunklogs "$U" "$CUC" "$ACKT" "$U0" 500)
ACKS=$(python - "$REQS" <<PY
import json,subprocess,sys
reqs=json.loads(sys.argv[1])
def rows(txt,chain,rpc):
    out=[]
    for line in txt.strip().splitlines():
        h,b,cmd=line.split()
        ts=int(subprocess.check_output(['cast','block',b,'-f','timestamp','--rpc-url',rpc]).decode().strip())
        out.append(dict(tx=h,block=int(b),commandId=cmd,chain=chain,timestamp=ts))
    return out
acks=rows('''$BACKS''',84532,'$B')+rows('''$UACKS''',1301,'$U')
by={a['commandId'].lower():a for a in acks}
res=[]
for r in reqs:
    a=by.get(r['commandId'].lower())
    res.append(dict(step=r['step'],chainId=r['chainId'],commandId=r['commandId'],requestTx=r['tx'],ackTx=a and a['tx'],ackTime=a and a['timestamp']))
print(json.dumps(res))
PY
)
echo "split commands and acks: $ACKS"
ORDER_OK=$(python - "$ACKS" <<PY
import json,sys
a=json.loads(sys.argv[1])
commit=[x['ackTime'] for x in a if x['step']==2]
resume=[x['ackTime'] for x in a if x['step']==3]
ok=len(commit)==2 and len(resume)==2 and None not in commit and None not in resume and max(commit)<=min(resume)
print('true' if ok else 'false')
PY
)
echo "every chain acked the commit before any chain resumed: $ORDER_OK"

OUT=evidence/phase6-split-$EFF.json
cat > "$OUT" <<JSON
{"scenario":"phase6-split-10-for-1","splitId":$SID,"effectiveTime":$EFF,"ratio":"10/1",
 "addresses":{"chidi":"$CHIDI","deployer":"$ME","register":"$REG","karryrLending":"$LB","naiveLendingControl":"$NAIVE","pool":"$POOL","orders":"$ORD","alerts":"$ALR"},
 "setupTxs":{"gasToChidi":"$T_GAS","issueDeployer":"$T_ISS_ME","mintKusd":"$T_KUSD","poolLiquidity":"$T_LIQ","order":"$T_ORD","alert":"$T_ALR","issueChidi":"$T_ISS_C",
   "chidiDepositKarryr":"$C3","chidiDepositNaive":"$C4","chidiBorrowKarryr":"$C5","chidiBorrowNaive":"$C6"},
 "declareTx":"$T_DECL",
 "before":$BEFORE,
 "after":$AFTER,
 "lasna":{"splitStates":$STATES,"splitRequested":$REQS,"multiplierCommitted":$MULT},
 "commandsAndAcks":$ACKS,
 "everyChainAckedCommitBeforeResume":$ORDER_OK,
 "naiveLiquidationTx":"$T_NAIVE_LIQ",
 "karryrLiquidationSimulation":"$KARRYR_LIQ","karryrLiquidationRevertedHealthy":$KARRYR_LIQ_HEALTHY}
JSON
echo "wrote $OUT"
