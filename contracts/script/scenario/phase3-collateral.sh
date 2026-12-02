#!/usr/bin/env bash
# Phase 3 gate (KARRYR Rights): shares posted as loan collateral earn the dividend for the depositor, not the lender.
#   Alice (deployer) issues 1000 kAAPL on Base, sends 100 to a fresh Bob wallet (funded with a little gas).
#   Bob deposits 60 into KarryrLending and borrows 1000 kUSD against it. Alice declares 0.5 kUSD/share.
#   After the cut: Bob is entitled to 50 (40 wallet + 60 collateral), the lending contract to 0.
# Bob's generated key lives only in this process's memory; it is never printed or written.
# Writes evidence/phase3-collateral-<recordTime>.json. Every value is read from chain.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
K=$DEPLOYER_PRIVATE_KEY; ALICE=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; L=$LASNA_RPC
J=evidence/deploy-phase3.json
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); ISS=$(j "['issuer']['address']")
SB=$(j "['baseSepolia']['stock']"); PB=$(j "['baseSepolia']['payout']"); KB=$(j "['baseSepolia']['kusd']"); LB=$(j "['baseSepolia']['lending']")
APS=${APS:-500000}; LEAD=${LEAD:-60}; PAYLAG=${PAYLAG:-120}
W=$(cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'],d['private_key'])")
read -r BOB BOBK <<< "$W"; unset W
echo "bob=$BOB (fresh wallet; key kept in memory only)"

txk() {
  local key=$1; shift; local out n
  for n in 1 2 3 4; do
    out=$(cast send "$@" --private-key "$key" 2>&1) && break
    echo "$out" | grep -q "nonce too low" || break; sleep 4
  done
  echo "$out" | grep -q '^status *1' || { echo "FAILED: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}
tx() { txk "$K" "$@"; }
now() { cast block latest -f timestamp --rpc-url "$1"; }
wait_until() { while [ "$(now "$2")" -lt "$1" ]; do timeout 2 tail -f /dev/null || true; done; }
call() { cast call "$@" --rpc-url "$B" | awk '{print $1}'; }
DIVSIG="divs(uint256)(uint8,uint8,uint256,uint256,uint256,int256,int256,int256,int256,uint256)"
L0=$(cast block-number --rpc-url "$L")

GAS_TX=$(tx "$BOB" --value 0.0005ether --rpc-url "$B"); echo "gas to bob $GAS_TX"
ISSUE_TX=$(tx "$SB" "issue(address,uint256)" "$ALICE" 1000000000000000000000 --rpc-url "$B"); echo "issue $ISSUE_TX"
TOBOB_TX=$(tx "$SB" "transferRaw(address,uint256)" "$BOB" 100000000000000000000 --rpc-url "$B"); echo "to bob $TOBOB_TX"
APPROVE_TX=$(txk "$BOBK" "$SB" "approve(address,uint256)" "$LB" 60000000000000000000 --rpc-url "$B"); echo "approve $APPROVE_TX"
DEPOSIT_TX=$(txk "$BOBK" "$LB" "deposit(uint256)" 60000000000000000000 --rpc-url "$B"); echo "deposit 60 $DEPOSIT_TX"
BORROW_TX=$(txk "$BOBK" "$LB" "borrow(uint256)" 1000000000 --rpc-url "$B"); echo "borrow 1000 kUSD $BORROW_TX"
unset BOBK
RT=$(( $(now "$B") + LEAD )); PT=$(( RT + PAYLAG ))
DECL_TX=$(tx "$ISS" "declareDividend(uint256,uint256,uint256)" "$APS" "$RT" "$PT" --rpc-url "$B")
AID=$(cast receipt "$DECL_TX" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
echo "declared action $AID recordTime $RT payTime $PT ($DECL_TX)"

LEND_RAW=$(call "$SB" "rawBalanceOf(address)(uint256)" "$LB")
BOB_RAW=$(call "$SB" "rawBalanceOf(address)(uint256)" "$BOB")
CUST_CHAIN=$(call "$LB" "custodyRawAt(address,uint256)(uint256)" "$BOB" "$(now "$B")")
echo "at declare: lending holds $LEND_RAW raw, bob wallet $BOB_RAW raw, bob collateral (lending record) $CUST_CHAIN"

state() { cast call "$REG" "$DIVSIG" "$AID" --rpc-url "$L" | head -1; }
END=$((SECONDS + 400)); ST=0
while [ $SECONDS -lt $END ]; do
  ST=$(state); echo "lasna t=$(now "$L") state=$ST"
  [ "$ST" -ge 3 ] && break
  timeout 8 tail -f /dev/null || true
done
[ "$ST" -ge 3 ] || { echo "dividend did not open (state $ST)" >&2; exit 1; }
CUST_REG=$(cast call "$REG" "custody(uint256,address,address)(int256)" 84532 "$LB" "$BOB" --rpc-url "$L" | awk '{print $1}')
ENT_A=$(call "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$ALICE")
ENT_B=$(call "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$BOB")
ENT_L=$(call "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$LB")
echo "entitlements alice=$ENT_A bob=$ENT_B lending=$ENT_L (register custody mirror bob=$CUST_REG)"

wait_until "$PT" "$B"
KL0=$(call "$KB" "balanceOf(address)(uint256)" "$LB"); KBOB0=$(call "$KB" "balanceOf(address)(uint256)" "$BOB"); KA0=$(call "$KB" "balanceOf(address)(uint256)" "$ALICE")
PAY_TX=$(tx "$PB" "pushPay(uint256,address[])" "$AID" "[$ALICE,$BOB,$LB]" --rpc-url "$B"); echo "pushPay $PAY_TX"
KL1=$(call "$KB" "balanceOf(address)(uint256)" "$LB"); KBOB1=$(call "$KB" "balanceOf(address)(uint256)" "$BOB"); KA1=$(call "$KB" "balanceOf(address)(uint256)" "$ALICE")
PAIDT=$(cast keccak 'Paid(uint256,address,uint256,uint256)')
PAIDTO=$(cast receipt "$PAY_TX" --rpc-url "$B" --json | python -c "
import sys,json
print(json.dumps(['0x'+l['topics'][2][-40:] for l in json.load(sys.stdin)['logs'] if l['topics'][0]=='$PAIDT']))")
echo "received alice=$((KA1-KA0)) bob=$((KBOB1-KBOB0)) lending=$((KL1-KL0)); Paid to $PAIDTO"

timeout 20 tail -f /dev/null || true
DIV=$(cast call "$REG" "$DIVSIG" "$AID" --rpc-url "$L" | awk '{print $1}' | tr '\n' ' ')
evlog() { cast logs --from-block "$L0" --to-block latest --address "$REG" "$(cast keccak "$1")" "$(printf '0x%064x' "$AID")" --rpc-url "$L" --json; }
BAL_JSON=$(evlog "DividendBalance(uint256,int256,int256,int256,int256)" | python -c "
import sys,json
def s(h):
  v=int(h,16); return v-(1<<256) if v>=1<<255 else v
out=[]
for l in json.load(sys.stdin):
  d=l['data'][2:]; w=[d[i:i+64] for i in range(0,len(d),64)]
  out.append({'tx':l['transactionHash'],'total':str(s(w[0])),'allocated':str(s(w[1])),'withheld':str(s(w[2])),'residual':str(s(w[3]))})
print(json.dumps(out))")
STATES=$(evlog "DividendState(uint256,uint8)" | python -c "
import sys,json
print(json.dumps([{'tx':l['transactionHash'],'state':int(l['data'],16)} for l in json.load(sys.stdin)]))")
FUNDREQ=$(evlog "FundRequested(uint256,bytes32,uint256)" | python -c "
import sys,json
print(json.dumps([l['transactionHash'] for l in json.load(sys.stdin)]))")
echo "register div: $DIV"; echo "balance: $BAL_JSON"; echo "states: $STATES"

OUT=evidence/phase3-collateral-$RT.json
cat > "$OUT" <<JSON
{"scenario":"phase3-collateral-depositor-paid","actionId":$AID,"amountPerShare":$APS,"recordTime":$RT,"payTime":$PT,
 "addresses":{"alice":"$ALICE","bob":"$BOB","lending":"$LB","payout":"$PB"},
 "txs":{"gasToBob":"$GAS_TX","issue":"$ISSUE_TX","toBob":"$TOBOB_TX","approve":"$APPROVE_TX","deposit":"$DEPOSIT_TX","borrow":"$BORROW_TX","declare":"$DECL_TX","pushPay":"$PAY_TX"},
 "atDeclare":{"lendingRaw":"$LEND_RAW","bobWalletRaw":"$BOB_RAW","bobCollateralRawOnLending":"$CUST_CHAIN"},
 "registerCustodyMirrorBob":"$CUST_REG",
 "reactive":{"fundRequestTxs":$FUNDREQ,"states":$STATES,"dividendBalance":$BAL_JSON},
 "entitlements":{"alice":"$ENT_A","bob":"$ENT_B","lending":"$ENT_L"},
 "received":{"alice":"$((KA1-KA0))","bob":"$((KBOB1-KBOB0))","lending":"$((KL1-KL0))"},
 "paidTo":$PAIDTO,
 "registerDivFinal":"$DIV"}
JSON
echo "wrote $OUT"
