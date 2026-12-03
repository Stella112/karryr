#!/usr/bin/env bash
# Phase 8 gate (mandate options): reinvest and savings both execute in one dividend cycle, with no user action at
# pay time.
#   Deployer seeds the demo pool (1000 kAAPL + 100,000 kUSD -> $100). Ivy (fresh wallet, a little gas) holds
#   100 kAAPL and sets a mandate: 60% reinvest (buy kAAPL from the pool), 40% savings (to a fresh savings address).
#   Dividend 0.5 kUSD/share -> 50 kUSD: 30 kUSD buys kAAPL for Ivy, 20 kUSD to savings. Paid by the Register's
#   pay-time command. Ivy's key lives only in this process's memory. Writes evidence/phase8-options-<rt>.json.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
K=$DEPLOYER_PRIVATE_KEY; ME=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; L=$LASNA_RPC
J=evidence/deploy-phase8.json
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); ISS=$(j "['issuer']['address']")
SB=$(j "['baseSepolia']['stock']"); KB=$(j "['baseSepolia']['kusd']"); PB=$(j "['baseSepolia']['payout']")
MND=$(j "['mandates']['address']"); POOL=$(j "['sync']['pool']")
APS=${APS:-500000}; LEAD=${LEAD:-60}; PAYLAG=${PAYLAG:-60}
DIVSIG="divs(uint256)(uint8,uint8,uint256,uint256,uint256,int256,int256,int256,int256,uint256)"

txk() {
  local key=$1; shift; local out n
  for n in 1 2 3 4; do
    out=$(cast send "$@" --private-key "$key" --rpc-url "$B" 2>&1) && break
    echo "$out" | grep -q "nonce too low" || break; sleep 4
  done
  echo "$out" | grep -q '^status *1' || { echo "FAILED: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}
tx() { txk "$K" "$@"; }
now() { cast block latest -f timestamp --rpc-url "$1"; }
cb() { cast call "$@" --rpc-url "$B" | awk '{print $1}'; }
pause() { timeout "$1" tail -f /dev/null || true; }
newkey() { cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'],d['private_key'])"; }

read -r IVY IVK <<< "$(newkey)"; SAVE=$(newkey | awk '{print $1}')
echo "ivy=$IVY savings=$SAVE (keys in memory only)"
L0=$(cast block-number --rpc-url "$L")

G=$(tx "$IVY" --value 0.0003ether); echo "gas to ivy $G"
S1=$(tx "$SB" "issue(address,uint256)" "$ME" 1000000000000000000000)
S2=$(tx "$KB" "mint(address,uint256)" "$ME" 100000000000)
S3=$(tx "$SB" "approve(address,uint256)" "$POOL" 1000000000000000000000)
S4=$(tx "$KB" "approve(address,uint256)" "$POOL" 100000000000)
LIQ=$(tx "$POOL" "addLiquidity(uint256,uint256)" 1000000000000000000000 100000000000); echo "pool liquidity $LIQ"
ISS_IVY=$(tx "$SB" "issue(address,uint256)" "$IVY" 100000000000000000000); echo "issue 100 -> ivy $ISS_IVY"
MAND=$(txk "$IVK" "$MND" "setMandate(uint16,uint16,uint16,address)" 0 6000 4000 "$SAVE"); echo "ivy mandate 60% reinvest / 40% savings $MAND"
unset IVK
P0=$(cb "$POOL" "price()(uint256)"); RS0=$(cb "$POOL" "reserveShares()(uint256)"); RC0=$(cb "$POOL" "reserveCash()(uint256)")
SH0=$(cb "$SB" "rawBalanceOf(address)(uint256)" "$IVY")

RT=$(( $(now "$B") + LEAD )); PT=$(( RT + PAYLAG ))
DECL=$(tx "$ISS" "declareDividend(uint256,uint256,uint256)" "$APS" "$RT" "$PT")
AID=$(cast receipt "$DECL" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
B0=$(cast receipt "$DECL" blockNumber --rpc-url "$B")
echo "declared action $AID rt $RT pt $PT ($DECL). No further transactions from anyone."

state() { cast call "$REG" "$DIVSIG" "$AID" --rpc-url "$L" | head -1; }
END=$((SECONDS + 600)); ST=0; LAST=-1
while [ $SECONDS -lt $END ]; do
  ST=$(state); [ "$ST" != "$LAST" ] && echo "lasna t=$(now "$L") state=$ST"; LAST=$ST
  [ "$ST" -ge 5 ] && break
  pause 8
done
[ "$ST" = 5 ] || { echo "dividend not closed (state $ST)" >&2; exit 1; }

# find the pay tx: Paid on the Base payout (eth_getLogs limited to 200 blocks: scan in chunks)
PAIDT=$(cast keccak 'Paid(uint256,address,uint256,uint256)'); PAY_TX=""; HEAD=$(cast block-number --rpc-url "$B"); S=$B0
while [ -z "$PAY_TX" ] && [ "$S" -le "$HEAD" ]; do
  E=$((S + 199)); [ "$E" -gt "$HEAD" ] && E=$HEAD
  PAY_TX=$(cast logs --from-block "$S" --to-block "$E" --address "$PB" "$PAIDT" --rpc-url "$B" --json | python -c "
import sys,json;L=json.load(sys.stdin);print(L[0]['transactionHash'] if isinstance(L,list) and L else '')")
  S=$((E + 1))
done
REC=$(cast receipt "$PAY_TX" --rpc-url "$B" --json)
PAY_FROM=$(echo "$REC" | python -c "import sys,json;print(json.load(sys.stdin)['from'])")
MEXT=$(cast keccak 'MandateExecuted(uint256,address,uint256,uint256,uint256,uint256,uint256)')
REIT=$(cast keccak 'Reinvested(uint256,address,uint256,uint256)')
SWAPT=$(cast keccak 'Swap(address,bool,uint256,uint256)')
DEC=$(echo "$REC" | python -c "
import sys,json
r=json.load(sys.stdin); out={'mandateExecuted':[],'reinvested':[],'poolSwap':[]}
for l in r['logs']:
  t=l['topics'][0]; d=l['data'][2:]; w=[int(d[i:i+64],16) for i in range(0,len(d),64)]
  if t=='$MEXT': out['mandateExecuted'].append(dict(holder='0x'+l['topics'][2][-40:],amount=str(w[0]),repaid=str(w[1]),reinvested=str(w[2]),saved=str(w[3]),residual=str(w[4])))
  if t=='$REIT': out['reinvested'].append(dict(holder='0x'+l['topics'][2][-40:],cashIn=str(w[0]),sharesOut=str(w[1])))
  if t=='$SWAPT': out['poolSwap'].append(dict(trader='0x'+l['topics'][1][-40:],sharesIn=bool(w[0]),amountIn=str(w[1]),amountOut=str(w[2])))
print(json.dumps(out))")
SH1=$(cb "$SB" "rawBalanceOf(address)(uint256)" "$IVY"); KSAVE=$(cb "$KB" "balanceOf(address)(uint256)" "$SAVE"); KIVY=$(cb "$KB" "balanceOf(address)(uint256)" "$IVY")
P1=$(cb "$POOL" "price()(uint256)")
echo "pay tx $PAY_TX sent by $PAY_FROM"
echo "decoded: $DEC"
echo "ivy kAAPL raw $SH0 -> $SH1 (+$((SH1 - SH0)) bought); savings received $KSAVE kUSD; ivy kUSD $KIVY; pool price $P0 -> $P1"

OUT=evidence/phase8-options-$RT.json
cat > "$OUT" <<JSON
{"scenario":"phase8-mandate-reinvest-and-savings","actionId":$AID,"amountPerShare":$APS,"recordTime":$RT,"payTime":$PT,
 "addresses":{"ivy":"$IVY","savings":"$SAVE","mandates":"$MND","pool":"$POOL","payout":"$PB"},
 "txs":{"poolLiquidity":"$LIQ","issueIvy":"$ISS_IVY","setMandate":"$MAND","declare":"$DECL","pay":"$PAY_TX"},
 "payTxFrom":"$PAY_FROM","decoded":$DEC,
 "pool":{"priceBefore":"$P0","priceAfter":"$P1","reserveSharesBefore":"$RS0","reserveCashBefore":"$RC0"},
 "ivySharesRaw":{"before":"$SH0","after":"$SH1"},"savingsReceived":"$KSAVE","ivyKusd":"$KIVY","finalState":$ST}
JSON
echo "wrote $OUT"
