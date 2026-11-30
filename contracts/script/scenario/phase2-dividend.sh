#!/usr/bin/env bash
# Phase 2 gate: one record date, a holder mid-bridge at the cut.
#   Alice (deployer) gets 1000 kAAPL on Base, sends 200 to Carol, declares a dividend (0.5 kUSD/share),
#   bridges 300 to Bob on Unichain ~10 s before the record time (mint lands after it), waits for the cut,
#   then pays everyone twice over (second push must pay nothing).
# Writes evidence/phase2-dividend-<recordTime>.json. Every value is read from chain.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
K=$DEPLOYER_PRIVATE_KEY; ALICE=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; U=$UNICHAIN_SEPOLIA_RPC; L=$LASNA_RPC
J=evidence/deploy-phase2.json
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); ISS=$(j "['issuer']['address']")
SB=$(j "['baseSepolia']['stock']"); BB=$(j "['baseSepolia']['bridge']"); PB=$(j "['baseSepolia']['payout']"); KB=$(j "['baseSepolia']['kusd']")
SU=$(j "['unichainSepolia']['stock']"); PU=$(j "['unichainSepolia']['payout']"); KU=$(j "['unichainSepolia']['kusd']")
APS=${APS:-500000}; LEAD=${LEAD:-75}; PAYLAG=${PAYLAG:-150}
BOB=$(cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'])")
CAROL=$(cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'])")
echo "bob=$BOB carol=$CAROL (fresh receive-only addresses; keys discarded)"

tx() { local out; out=$(cast send "$@" --private-key "$K"); echo "$out" | grep -q '^status *1' || { echo "FAILED: $out" >&2; exit 1; }; echo "$out" | awk '/^transactionHash/{print $2}'; }
ts() { cast block "$(cast receipt "$1" blockNumber --rpc-url "$2")" -f timestamp --rpc-url "$2"; }
now() { cast block latest -f timestamp --rpc-url "$1"; }
wait_until() { while [ "$(now "$2")" -lt "$1" ]; do timeout 2 tail -f /dev/null || true; done; }
L0=$(cast block-number --rpc-url "$L"); U0=$(cast block-number --rpc-url "$U")
BU=$(j "['unichainSepolia']['bridge']")

ISSUE_TX=$(tx "$SB" "issue(address,uint256)" "$ALICE" 1000000000000000000000 --rpc-url "$B"); echo "issue $ISSUE_TX"
CAROL_TX=$(tx "$SB" "transferRaw(address,uint256)" "$CAROL" 200000000000000000000 --rpc-url "$B"); echo "to carol $CAROL_TX"
RT=$(( $(now "$B") + LEAD )); PT=$(( RT + PAYLAG ))
DECL_TX=$(tx "$ISS" "declareDividend(uint256,uint256,uint256)" "$APS" "$RT" "$PT" --rpc-url "$B")
AID=$(cast receipt "$DECL_TX" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
echo "declared action $AID recordTime $RT payTime $PT ($DECL_TX)"

wait_until $((RT - 10)) "$B"
BURN_TX=$(tx "$BB" "bridge(uint256,uint256,address)" 300000000000000000000 1301 "$BOB" --rpc-url "$B")
BURN_TS=$(ts "$BURN_TX" "$B"); echo "bridge 300 -> bob burn $BURN_TX at $BURN_TS (rt-$((RT - BURN_TS)))"
[ "$BURN_TS" -le "$RT" ] || { echo "burn landed after record time; rerun with larger LEAD" >&2; exit 1; }

state() { cast call "$REG" "divs(uint256)(uint8,uint8,uint256,uint256,uint256,int256,int256,int256,int256,uint256)" "$AID" --rpc-url "$L" | head -1; }
END=$((SECONDS + 400)); ST=0
while [ $SECONDS -lt $END ]; do
  ST=$(state); echo "lasna t=$(now "$L") state=$ST"
  [ "$ST" -ge 3 ] && break
  timeout 8 tail -f /dev/null || true
done
[ "$ST" -ge 3 ] || { echo "dividend did not open (state $ST)" >&2; }

BOB_MINT_BAL=$(cast call "$SU" "rawBalanceOf(address)(uint256)" "$BOB" --rpc-url "$U" | awk '{print $1}')
MINT=$(cast logs --from-block "$U0" --to-block latest --address "$BU" "$(cast keccak 'BridgeMint(bytes32,address,uint256,uint256)')" --rpc-url "$U" --json | python -c "
import sys,json;L=json.load(sys.stdin);print(L[0]['transactionHash'],int(L[0]['data'][66:130],16)) if L else print('none 0')")
read MINT_TX MINT_TS <<< "$MINT"; echo "bob mint $MINT_TX at $MINT_TS (rt+$((MINT_TS - RT))) bobRaw=$BOB_MINT_BAL"
[ "$BOB_MINT_BAL" = 300000000000000000000 ] || { echo "bob's mint did not land" >&2; exit 1; }
ENT_A=$(cast call "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$ALICE" --rpc-url "$B" | awk '{print $1}')
ENT_C=$(cast call "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$CAROL" --rpc-url "$B" | awk '{print $1}')
ENT_B=$(cast call "$PU" "entitlement(uint256,address)(uint256)" "$AID" "$BOB" --rpc-url "$U" | awk '{print $1}')
ENT_B_ON_BASE=$(cast call "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$BOB" --rpc-url "$B" | awk '{print $1}')
echo "entitlements alice=$ENT_A carol=$ENT_C bob(uni)=$ENT_B bob(base)=$ENT_B_ON_BASE"

wait_until "$PT" "$B"; wait_until "$PT" "$U"
KA0=$(cast call "$KB" "balanceOf(address)(uint256)" "$ALICE" --rpc-url "$B" | awk '{print $1}')
PAY_B1=$(tx "$PB" "pushPay(uint256,address[])" "$AID" "[$ALICE,$CAROL,$BOB]" --rpc-url "$B")
PAY_U1=$(tx "$PU" "pushPay(uint256,address[])" "$AID" "[$BOB,$ALICE,$CAROL]" --rpc-url "$U")
PAY_B2=$(tx "$PB" "pushPay(uint256,address[])" "$AID" "[$ALICE,$CAROL,$BOB]" --rpc-url "$B")
PAY_U2=$(tx "$PU" "pushPay(uint256,address[])" "$AID" "[$BOB,$ALICE,$CAROL]" --rpc-url "$U")
paidlogs() { cast receipt "$1" --rpc-url "$2" --json | python -c "
import sys,json;t='$(cast keccak 'Paid(uint256,address,uint256,uint256)')';print(sum(1 for l in json.load(sys.stdin)['logs'] if l['topics'][0]==t))"; }
N_B1=$(paidlogs "$PAY_B1" "$B"); N_U1=$(paidlogs "$PAY_U1" "$U"); N_B2=$(paidlogs "$PAY_B2" "$B"); N_U2=$(paidlogs "$PAY_U2" "$U")
echo "Paid events: base first=$N_B1 uni first=$N_U1 base second=$N_B2 uni second=$N_U2"
KA1=$(cast call "$KB" "balanceOf(address)(uint256)" "$ALICE" --rpc-url "$B" | awk '{print $1}')
KC=$(cast call "$KB" "balanceOf(address)(uint256)" "$CAROL" --rpc-url "$B" | awk '{print $1}')
KBOB_U=$(cast call "$KU" "balanceOf(address)(uint256)" "$BOB" --rpc-url "$U" | awk '{print $1}')
KBOB_B=$(cast call "$KB" "balanceOf(address)(uint256)" "$BOB" --rpc-url "$B" | awk '{print $1}')
echo "received alice=$((KA1 - KA0)) carol=$KC bob(uni)=$KBOB_U bob(base)=$KBOB_B"

# let the Register see the Paid events
timeout 20 tail -f /dev/null || true
DIV=$(cast call "$REG" "divs(uint256)(uint8,uint8,uint256,uint256,uint256,int256,int256,int256,int256,uint256)" "$AID" --rpc-url "$L" | awk '{print $1}' | tr '\n' ' ')
echo "register div: $DIV"
evlog() { cast logs --from-block "$L0" --to-block latest --address "$REG" "$(cast keccak "$1")" "$(printf '0x%064x' "$AID")" --rpc-url "$L" --json; }
INV=$(evlog "Invariant(uint256,int256,int256,int256,int256,bool)" | python -c "
import sys,json
from eth_abi import decode
" 2>/dev/null || true)
INV_JSON=$(evlog "Invariant(uint256,int256,int256,int256,int256,bool)" | python -c "
import sys,json
L=json.load(sys.stdin)
def s(h):
  v=int(h,16); return v-(1<<256) if v>=1<<255 else v
out=[]
for l in L:
  d=l['data'][2:]; w=[d[i:i+64] for i in range(0,len(d),64)]
  out.append({'tx':l['transactionHash'],'supplyBase':str(s(w[0])),'supplyUni':str(s(w[1])),'inTransit':str(s(w[2])),'total':str(s(w[3])),'holds':int(w[4],16)==1})
print(json.dumps(out))")
BAL_JSON=$(evlog "DividendBalance(uint256,int256,int256,int256,int256)" | python -c "
import sys,json
L=json.load(sys.stdin)
def s(h):
  v=int(h,16); return v-(1<<256) if v>=1<<255 else v
out=[]
for l in L:
  d=l['data'][2:]; w=[d[i:i+64] for i in range(0,len(d),64)]
  out.append({'tx':l['transactionHash'],'total':str(s(w[0])),'allocated':str(s(w[1])),'withheld':str(s(w[2])),'residual':str(s(w[3]))})
print(json.dumps(out))")
STATES=$(evlog "DividendState(uint256,uint8)" | python -c "
import sys,json;print(json.dumps([{'tx':l['transactionHash'],'state':int(l['data'],16)} for l in json.load(sys.stdin)]))")
FUNDREQ=$(evlog "FundRequested(uint256,bytes32,uint256)" | python -c "
import sys,json;print(json.dumps([l['transactionHash'] for l in json.load(sys.stdin)]))")
echo "invariant: $INV_JSON"; echo "balance: $BAL_JSON"

OUT=evidence/phase2-dividend-$RT.json
cat > "$OUT" <<JSON
{"scenario":"phase2-dividend-mid-bridge","actionId":$AID,"amountPerShare":$APS,"recordTime":$RT,"payTime":$PT,
 "holders":{"alice":"$ALICE","carol":"$CAROL","bob":"$BOB"},
 "txs":{"issue":"$ISSUE_TX","toCarol":"$CAROL_TX","declare":"$DECL_TX","bridgeBurn":"$BURN_TX",
        "pushPayBase1":"$PAY_B1","pushPayUni1":"$PAY_U1","pushPayBase2":"$PAY_B2","pushPayUni2":"$PAY_U2"},
 "bridgeBurnTs":$BURN_TS,"bobMintTx":"$MINT_TX","bobMintTs":$MINT_TS,
 "reactive":{"fundRequestTxs":$FUNDREQ,"states":$STATES,"invariant":$INV_JSON,"dividendBalance":$BAL_JSON},
 "entitlements":{"aliceBase":"$ENT_A","carolBase":"$ENT_C","bobUni":"$ENT_B","bobBase":"$ENT_B_ON_BASE"},
 "paidEventCounts":{"baseFirst":$N_B1,"uniFirst":$N_U1,"baseSecond":$N_B2,"uniSecond":$N_U2},
 "received":{"alice":"$((KA1 - KA0))","carol":"$KC","bobUni":"$KBOB_U","bobBase":"$KBOB_B"},
 "bobUniRawBalanceAfterMint":"$BOB_MINT_BAL",
 "registerDivFinal":"$DIV"}
JSON
echo "wrote $OUT"
