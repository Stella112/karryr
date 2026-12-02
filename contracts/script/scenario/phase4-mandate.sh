#!/usr/bin/env bash
# Phase 4 gate (KARRYR Mandates): a dividend repays real Aave v3 debt on Base Sepolia with no user action at pay time.
#   Alice (deployer) is the Aave test borrower: (once) USDT from the Aave testnet faucet is supplied as collateral
#   (WBTC reserve was at its supply cap on 2026-12-03)
#   and USDC is borrowed (variable). Alice sets an 80/20 mandate: 80% repays her Aave USDC debt, 20% to a savings
#   address. Alice holds 800 kAAPL, Carol (no mandate) 200. Dividend 0.5 kUSD/share.
#   Nobody calls pushPay/claim: KarryrRegister sends the pay-time command; Payout routes Alice's 400 kUSD through
#   KarryrMandates → router (kUSD→USDC 1:1, demo) → IPool.repay(usdc, 320, 2, alice); 80 kUSD to savings.
# Reads Aave debt with getUserAccountData and the variable debt token at the block before and the block of the pay.
# Writes evidence/phase4-mandate-<recordTime>.json. Every value is read from chain.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
K=$DEPLOYER_PRIVATE_KEY; ALICE=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; L=$LASNA_RPC
J=evidence/deploy-phase4.json
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); ISS=$(j "['issuer']['address']")
SB=$(j "['baseSepolia']['stock']"); PB=$(j "['baseSepolia']['payout']"); KB=$(j "['baseSepolia']['kusd']")
MND=$(j "['mandates']['address']"); RTR=$(j "['mandates']['router']")
POOL=0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27
USDC=0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f
COLL=0x0a215D8ba66387DCA84B284D18c3B4ec3de6E54a # Aave test USDT, 6 dp, no supply cap, LTV 80.5%
COLL_AMT=${COLL_AMT:-2000000000} # 2,000 USDT
FAUCET=0xD9145b5F45Ad4519c7ACcD6E0A4A82e83bB8A6Dc
VDEBT=0xfb3e85601b7feb3691bbb8779ef0e1069e347204 # variableDebtBasSepUSDC (from getReserveData(USDC))
APS=${APS:-500000}; LEAD=${LEAD:-60}; PAYLAG=${PAYLAG:-60}; BORROW=${BORROW:-1000000000}

tx() {
  local out n
  for n in 1 2 3 4; do
    out=$(cast send "$@" --private-key "$K" 2>&1) && break
    echo "$out" | grep -q "nonce too low" || break; sleep 4
  done
  echo "$out" | grep -q '^status *1' || { echo "FAILED: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}
now() { cast block latest -f timestamp --rpc-url "$1"; }
call() { cast call "$@" --rpc-url "$B" | awk '{print $1}'; }
acct() { cast call "$POOL" "getUserAccountData(address)(uint256,uint256,uint256,uint256,uint256,uint256)" "$ALICE" --block "$1" --rpc-url "$B" | awk '{print $1}' | tr '\n' ' '; }
vdebt() { cast call "$VDEBT" "balanceOf(address)(uint256)" "$ALICE" --block "$1" --rpc-url "$B" | awk '{print $1}'; }
DIVSIG="divs(uint256)(uint8,uint8,uint256,uint256,uint256,int256,int256,int256,int256,uint256)"
SAVINGS=$(cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'])")
CAROL=$(cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'])")
echo "savings=$SAVINGS carol=$CAROL (receive-only)"
L0=$(cast block-number --rpc-url "$L")

if [ -n "${RESUME_DECL:-}" ]; then
  # Collect evidence for an already-run cycle (e.g. after a post-close parsing failure). No transactions sent.
  DECL_TX=$RESUME_DECL; SETUP="{}"; MANDATE_TX=${RESUME_MANDATE:-}; ISSUE_TX=${RESUME_ISSUE:-}; CAROL_TX=${RESUME_CAROL:-}
  SAVINGS=$RESUME_SAVINGS; CAROL=$RESUME_CAROLADDR; SETUP=${RESUME_SETUP:-"{}"}
  AID=$(cast receipt "$DECL_TX" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
  B0=$(cast receipt "$DECL_TX" blockNumber --rpc-url "$B")
  read -r RT PT <<< "$(cast call "$REG" "$DIVSIG" "$AID" --rpc-url "$L" | awk 'NR==4||NR==5{print $1}' | tr '
' ' ')"
  L0=$(( $(cast block-number --rpc-url "$L") - ${RESUME_LASNA_BACK:-3000} ))
else
# ---- test borrower setup (once)
SETUP="{}"
if [ "$(vdebt latest)" = "0" ]; then
  F1=$(tx $FAUCET "mint(address,address,uint256)" $COLL "$ALICE" "$COLL_AMT" --rpc-url "$B"); echo "faucet USDT $F1"
  A1=$(tx $COLL "approve(address,uint256)" $POOL "$COLL_AMT" --rpc-url "$B"); echo "approve USDT $A1"
  S1=$(tx $POOL "supply(address,uint256,address,uint16)" $COLL "$COLL_AMT" "$ALICE" 0 --rpc-url "$B"); echo "supply USDT $S1"
  B1=$(tx $POOL "borrow(address,uint256,uint256,uint16,address)" $USDC "$BORROW" 2 0 "$ALICE" --rpc-url "$B"); echo "borrow USDC $B1"
  SETUP="{\"faucetUsdt\":\"$F1\",\"approveUsdt\":\"$A1\",\"supplyUsdt\":\"$S1\",\"borrowUsdc\":\"$B1\",\"borrowAmount\":\"$BORROW\"}"
fi
echo "alice aave account (collateralBase debtBase availBase liqThr ltv hf): $(acct latest)"

MANDATE_TX=$(tx "$MND" "setMandate(uint16,uint16,uint16,address)" 8000 0 2000 "$SAVINGS" --rpc-url "$B"); echo "mandate 80/20 $MANDATE_TX"
ISSUE_TX=$(tx "$SB" "issue(address,uint256)" "$ALICE" 1000000000000000000000 --rpc-url "$B"); echo "issue 1000 $ISSUE_TX"
CAROL_TX=$(tx "$SB" "transferRaw(address,uint256)" "$CAROL" 200000000000000000000 --rpc-url "$B"); echo "to carol $CAROL_TX"
RT=$(( $(now "$B") + LEAD )); PT=$(( RT + PAYLAG ))
DECL_TX=$(tx "$ISS" "declareDividend(uint256,uint256,uint256)" "$APS" "$RT" "$PT" --rpc-url "$B")
AID=$(cast receipt "$DECL_TX" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
B0=$(cast receipt "$DECL_TX" blockNumber --rpc-url "$B")
echo "declared action $AID recordTime $RT payTime $PT ($DECL_TX). No further transactions from anyone."

fi
state() { cast call "$REG" "$DIVSIG" "$AID" --rpc-url "$L" | head -1; }
END=$((SECONDS + 600)); ST=0; LAST=-1
while [ $SECONDS -lt $END ]; do
  ST=$(state); [ "$ST" != "$LAST" ] && echo "lasna t=$(now "$L") state=$ST"; LAST=$ST
  [ "$ST" -ge 5 ] && break
  timeout 8 tail -f /dev/null || true
done
[ "$ST" = 5 ] || { echo "dividend did not close (state $ST)" >&2; exit 1; }

PAIDT=$(cast keccak 'Paid(uint256,address,uint256,uint256)')
# Base Sepolia RPC limits eth_getLogs to 200 blocks (blocks are ~0.2 s): scan forward in chunks.
PAY_TX=""; HEAD=$(cast block-number --rpc-url "$B"); S=$B0
while [ -z "$PAY_TX" ] && [ "$S" -le "$HEAD" ]; do
  E=$((S + 199)); [ "$E" -gt "$HEAD" ] && E=$HEAD
  PAY_TX=$(cast logs --from-block "$S" --to-block "$E" --address "$PB" "$PAIDT" --rpc-url "$B" --json | python -c "
import sys,json;L=json.load(sys.stdin);print(L[0]['transactionHash'] if isinstance(L,list) and L else '')")
  S=$((E + 1))
done
[ -n "$PAY_TX" ] || { echo "no Paid log on Base" >&2; exit 1; }
PAY_REC=$(cast receipt "$PAY_TX" --rpc-url "$B" --json)
PAY_BN=$(echo "$PAY_REC" | python -c "import sys,json;print(int(json.load(sys.stdin)['blockNumber'],16))")
PAY_FROM=$(echo "$PAY_REC" | python -c "import sys,json;print(json.load(sys.stdin)['from'])")
PAY_TS=$(cast block "$PAY_BN" -f timestamp --rpc-url "$B")
PRE=$((PAY_BN - 1))
ACCT0=$(acct $PRE); ACCT1=$(acct $PAY_BN); VD0=$(vdebt $PRE); VD1=$(vdebt $PAY_BN)
REPAYT=$(cast keccak 'Repay(address,address,address,uint256,bool)')
MEXT=$(cast keccak 'MandateExecuted(uint256,address,uint256,uint256,uint256,uint256,uint256)')
DECODED=$(echo "$PAY_REC" | python -c "
import sys,json
r=json.load(sys.stdin); out={'repay':[], 'mandate':[], 'paid':[]}
for l in r['logs']:
  t=l['topics'][0]; d=l['data'][2:]; w=[int(d[i:i+64],16) for i in range(0,len(d),64)]
  if t=='$REPAYT' and l['address'].lower()=='$POOL'.lower():
    out['repay'].append({'reserve':'0x'+l['topics'][1][-40:],'user':'0x'+l['topics'][2][-40:],'repayer':'0x'+l['topics'][3][-40:],'amount':str(w[0])})
  if t=='$MEXT':
    out['mandate'].append({'holder':'0x'+l['topics'][2][-40:],'amount':str(w[0]),'repaid':str(w[1]),'reinvested':str(w[2]),'saved':str(w[3]),'residual':str(w[4])})
  if t=='$PAIDT':
    out['paid'].append({'to':'0x'+l['topics'][2][-40:],'amount':str(w[0])})
print(json.dumps(out))")
echo "pay tx $PAY_TX block $PAY_BN ts $PAY_TS (rt+$((PAY_TS-RT)), pt+$((PAY_TS-PT))) sent by $PAY_FROM"
echo "decoded: $DECODED"
echo "aave debt (variable debt token) block $PRE: $VD0 -> block $PAY_BN: $VD1 (fell by $((VD0 - VD1)))"
echo "getUserAccountData debtBase: $(echo $ACCT0 | awk '{print $2}') -> $(echo $ACCT1 | awk '{print $2}')"
KSAV=$(call "$KB" "balanceOf(address)(uint256)" "$SAVINGS"); KCAR=$(call "$KB" "balanceOf(address)(uint256)" "$CAROL")
echo "savings kUSD $KSAV, carol kUSD $KCAR"

evlog() { cast logs --from-block "$L0" --to-block latest --address "$REG" "$(cast keccak "$1")" "$(printf '0x%064x' "$AID")" --rpc-url "$L" --json; }
STATES=$(evlog "DividendState(uint256,uint8)" | python -c "
import sys,json
print(json.dumps([{'tx':l['transactionHash'],'state':int(l['data'],16)} for l in json.load(sys.stdin)]))")
PAYREQ=$(evlog "PayRequested(uint256,bytes32,uint256)" | python -c "
import sys,json
print(json.dumps([{'tx':l['transactionHash'],'chainId':int(l['data'],16)} for l in json.load(sys.stdin)]))")
BAL=$(evlog "DividendBalance(uint256,int256,int256,int256,int256)" | python -c "
import sys,json
print(json.dumps([{'tx':l['transactionHash'],'words':[str(int(l['data'][2+i*64:66+i*64],16)) for i in range(4)]} for l in json.load(sys.stdin)]))")
echo "states: $STATES"; echo "pay requested: $PAYREQ"

OUT=evidence/phase4-mandate-$RT.json
cat > "$OUT" <<JSON
{"scenario":"phase4-mandate-aave-repay","actionId":$AID,"amountPerShare":$APS,"recordTime":$RT,"payTime":$PT,
 "addresses":{"alice":"$ALICE","carol":"$CAROL","savings":"$SAVINGS","mandates":"$MND","router":"$RTR","payout":"$PB","aavePool":"$POOL","usdc":"$USDC","variableDebtToken":"$VDEBT"},
 "borrowerSetup":$SETUP,
 "txs":{"setMandate":"$MANDATE_TX","issue":"$ISSUE_TX","toCarol":"$CAROL_TX","declare":"$DECL_TX"},
 "payTx":{"hash":"$PAY_TX","block":$PAY_BN,"timestamp":$PAY_TS,"from":"$PAY_FROM","decoded":$DECODED},
 "aaveDebt":{"blockBefore":$PRE,"blockAt":$PAY_BN,"variableDebtBefore":"$VD0","variableDebtAfter":"$VD1",
   "accountDataBefore":"$ACCT0","accountDataAfter":"$ACCT1"},
 "received":{"savings":"$KSAV","carol":"$KCAR"},
 "reactive":{"states":$STATES,"payRequested":$PAYREQ,"dividendBalance":$BAL}}
JSON
echo "wrote $OUT"
