#!/usr/bin/env bash
# The KARRYR demo: one record date, five people, both chains, all live (deployment evidence/deploy-phase10.json).
#   Alice  bridges 100 kAAPL Base -> Unichain ~10 s before the record date: a naive snapshot (her raw balance on both
#          chains at the record time) pays $0; KARRYR credits her on Unichain.
#   Bob    has real Aave v3 USDC debt; holds 100 kAAPL, 60 of them as KARRYR loan collateral; mandate: 100% repay.
#          KARRYR pays Bob (not the lending contract) and his Aave debt falls by exactly his dividend.
#   Dami   80 unvested kAAPL in a vesting grant: paid to Dami.
#   Ezra   40 kAAPL behind an unclaimed gift link: the dividend is held, then delivered when he claims.
#   Chidi  after the dividend closes, a 10-for-1 split: the naive control market liquidates him, KARRYR does not.
#   The pools on both chains are re-priced at the ex-date. No pushPay: the Register's pay command pays everyone.
# Generated keys live only in this process. Writes evidence/demo-five-<recordTime>.json. Every value is read from chain.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
# Public RPCs drop connections now and then: retry any cast call that fails on the network (not on a revert).
cast() {
  local out rc n
  for n in 1 2 3 4 5 6; do
    out=$(command cast "$@" 2>&1); rc=$?
    if [ $rc -eq 0 ]; then printf '%s\n' "$out"; return 0; fi
    echo "$out" | grep -qiE "HTTP request failed|error sending request|dns error|timed out|connection|stream error|fork endpoint|502|503|504|429|nonce too low" || { printf '%s\n' "$out" >&2; return $rc; }
    sleep $((n * 3))
  done
  printf '%s\n' "$out" >&2; return $rc
}
K=$DEPLOYER_PRIVATE_KEY; ME=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; U=$UNICHAIN_SEPOLIA_RPC; L=$LASNA_RPC
J=${DEPLOY_JSON:-evidence/deploy-phase10.json}
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); ISS=$(j "['issuer']['address']")
SB=$(j "['baseSepolia']['stock']"); BB=$(j "['baseSepolia']['bridge']"); KB=$(j "['baseSepolia']['kusd']"); PB=$(j "['baseSepolia']['payout']"); LB=$(j "['baseSepolia']['lending']")
SU=$(j "['unichainSepolia']['stock']"); BU=$(j "['unichainSepolia']['bridge']"); KU=$(j "['unichainSepolia']['kusd']"); PU=$(j "['unichainSepolia']['payout']")
MND=$(j "['mandates']['address']"); RTR=$(j "['mandates']['router']")
POOLB=$(j "['sync']['pool']"); POOLU=$(j "['sync']['poolUni']"); NAIVE=$(j "['sync']['naiveLendingControlMarket']")
VEST=$(j "['rights']['vesting']"); LINK=$(j "['rights']['claimLink']")
AAVE=0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27; USDC=0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f
USDT=0x0a215D8ba66387DCA84B284D18c3B4ec3de6E54a; FAUCET=0xD9145b5F45Ad4519c7ACcD6E0A4A82e83bB8A6Dc
VDEBT=0xfb3e85601b7feb3691bbb8779ef0e1069e347204
APS=${APS:-500000}; LEAD=${LEAD:-150}; PAYLAG=${PAYLAG:-60}
E18=000000000000000000
# Funding guard (live lesson: a Reactive contract in debt silently drops events). Register and Watchdog must have no debt
# and at least MIN_RESERVE lREACT of credit at the system contract 0x8888…8888 before the run starts.
SYS=0x8888888888888888888888888888888888888888; MIN_RESERVE=${MIN_RESERVE:-3000000000000000000}; MIN_RESERVE_WD=${MIN_RESERVE_WD:-1000000000000000000}
WDG=$(j "['lasna']['watchdog']")
for pair in "$REG:$MIN_RESERVE" "$WDG:$MIN_RESERVE_WD"; do rc=${pair%%:*}; need=${pair#*:}
  d=$(cast call $SYS "debt(address)(uint256)" "$rc" --rpc-url "$L" | awk '{print $1}')
  r=$(cast call $SYS "reserves(address)(uint256)" "$rc" --rpc-url "$L" | awk '{print $1}')
  python -c "import sys;sys.exit(0 if int('$d')==0 and int('$r')>=int('$need') else 1)" || { echo "underfunded $rc: debt $d reserves $r (need debt 0, reserves >= $need); deposit via $SYS.depositTo" >&2; exit 1; }
done
DIVSIG="divs(uint256)(uint8,uint8,uint256,uint256,uint256,int256,int256,int256,int256,uint256)"

txk() { # key rpc args...
  local key=$1 rpc=$2; shift 2; local out n
  for n in 1 2 3 4 5; do
    out=$(cast send "$@" --private-key "$key" --rpc-url "$rpc" 2>&1) && break
    echo "$out" | grep -qi "nonce too low\|replacement\|timed out\|connection" || break; sleep 5
  done
  echo "$out" | grep -q '^status *1' || { echo "FAILED: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}
tb() { txk "$K" "$B" "$@"; }
tu() { txk "$K" "$U" "$@"; }
now() { cast block latest -f timestamp --rpc-url "$1"; }
cb() { cast call "$@" --rpc-url "$B" | awk '{print $1}'; }
cu() { cast call "$@" --rpc-url "$U" | awk '{print $1}'; }
pause() { timeout "$1" tail -f /dev/null || true; }
newkey() { cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'],d['private_key'])"; }
state() { cast call "$REG" "$DIVSIG" "$1" --rpc-url "$L" | awk 'NR==1'; }
wait_state() { # id target timeout
  local end=$((SECONDS + $3)) st=0 last=-1
  while [ $SECONDS -lt $end ]; do st=$(state "$1"); [ "$st" != "$last" ] && echo "  lasna t=$(now "$L") dividend state=$st"; last=$st; [ "$st" -ge "$2" ] && return 0; pause 8; done
  echo "dividend $1 did not reach state $2 (at $st)" >&2; exit 1
}
mint_seen() { cu "$SU" "rawBalanceOf(address)(uint256)" "$1"; }

read -r ALICE AK <<< "$(newkey)"; read -r BOB BK <<< "$(newkey)"; read -r EZRA EK <<< "$(newkey)"; read -r CHIDI CK <<< "$(newkey)"
DAMI=$(newkey | awk '{print $1}')
CODE=0x$(python -c "import secrets;print(secrets.token_hex(32))"); CODEHASH=$(cast keccak "$(cast abi-encode 'f(bytes32)' "$CODE")")
echo "alice=$ALICE bob=$BOB dami=$DAMI ezra=$EZRA chidi=$CHIDI (keys in memory only)"
L0=$(cast block-number --rpc-url "$L"); B0=$(cast block-number --rpc-url "$B"); U0=$(cast block-number --rpc-url "$U")
T_START=$(date +%s)

echo "== setup"
for w in "$ALICE" "$BOB" "$EZRA" "$CHIDI"; do tb "$w" --value 0.0006ether > /dev/null; done
# pools on both chains (deployer is the LP): Base directly; Unichain via the bridge
if [ "$(cb "$POOLB" "reserveShares()(uint256)")" = 0 ]; then
  tb "$SB" "issue(address,uint256)" "$ME" 2000$E18 > /dev/null
  tb "$KB" "mint(address,uint256)" "$ME" 100000000000 > /dev/null
  tb "$SB" "approve(address,uint256)" "$POOLB" 1000$E18 > /dev/null; tb "$KB" "approve(address,uint256)" "$POOLB" 100000000000 > /dev/null
  LIQB=$(tb "$POOLB" "addLiquidity(uint256,uint256)" 1000$E18 100000000000); echo "base pool seeded $LIQB"
  SEEDB=$(tb "$BB" "bridge(uint256,uint256,address)" 1000$E18 1301 "$ME"); echo "bridge 1000 to the deployer on Unichain for the Unichain pool $SEEDB"
  end=$((SECONDS + 2400)); while [ $SECONDS -lt $end ] && [ "$(mint_seen "$ME")" = 0 ]; do pause 8; done
  [ "$(mint_seen "$ME")" != 0 ] || { echo "pool seed mint did not land" >&2; exit 1; }
  tu "$KU" "mint(address,uint256)" "$ME" 100000000000 > /dev/null
  tu "$SU" "approve(address,uint256)" "$POOLU" 1000$E18 > /dev/null; tu "$KU" "approve(address,uint256)" "$POOLU" 100000000000 > /dev/null
  LIQU=$(tu "$POOLU" "addLiquidity(uint256,uint256)" 1000$E18 100000000000); echo "unichain pool seeded $LIQU"
else LIQB=reused; LIQU=reused; SEEDB=reused; fi

# Alice: 100 on Base (she bridges right before the record date)
IA=$(tb "$SB" "issue(address,uint256)" "$ALICE" 100$E18)
# Bob: real Aave debt (USDT collateral, USDC borrowed), 100 kAAPL, 60 as KARRYR collateral, mandate 100% repay
IB=$(tb "$SB" "issue(address,uint256)" "$BOB" 100$E18)
F1=$(tb "$FAUCET" "mint(address,address,uint256)" "$USDT" "$BOB" 300000000)
A1=$(txk "$BK" "$B" "$USDT" "approve(address,uint256)" "$AAVE" 300000000)
S1=$(txk "$BK" "$B" "$AAVE" "supply(address,uint256,address,uint16)" "$USDT" 300000000 "$BOB" 0)
BR=$(txk "$BK" "$B" "$AAVE" "borrow(address,uint256,uint256,uint16,address)" "$USDC" 100000000 2 0 "$BOB"); echo "bob borrows 100 USDC on Aave $BR"
A2=$(txk "$BK" "$B" "$SB" "approve(address,uint256)" "$LB" 60$E18)
DEP=$(txk "$BK" "$B" "$LB" "deposit(uint256)" 60$E18); echo "bob deposits 60 kAAPL as KARRYR collateral $DEP"
MAND=$(txk "$BK" "$B" "$MND" "setMandate(uint16,uint16,uint16,address)" 10000 0 0 0x0000000000000000000000000000000000000000); echo "bob mandate: 100% of dividends repay Aave $MAND"
if [ "$(cb "$RTR" "float()(uint256)")" -lt 1000000000 ]; then tb "$FAUCET" "mint(address,address,uint256)" "$USDC" "$RTR" 10000000000 > /dev/null; fi
# Dami: vesting grant 80; Ezra: gift link 40
tb "$SB" "issue(address,uint256)" "$ME" 120$E18 > /dev/null
tb "$SB" "approve(address,uint256)" "$VEST" 80$E18 > /dev/null; tb "$SB" "approve(address,uint256)" "$LINK" 40$E18 > /dev/null
GRANT=$(tb "$VEST" "grant(address,uint256,uint64,uint64,uint64)" "$DAMI" 80$E18 "$(now "$B")" 2592000 31536000); echo "dami vesting grant 80 $GRANT"
GIFT=$(tb "$LINK" "create(uint256,bytes32)" 40$E18 "$CODEHASH"); GID=$(( $(cb "$LINK" "giftCount()(uint256)") - 1 ))
HELD=$(cast call "$LINK" "gifts(uint256)(address,uint128,bytes32,address,address,uint256,bool)" "$GID" --rpc-url "$B" | sed -n 4p)
echo "ezra gift link 40 (gift $GID, held for $HELD) $GIFT"
unset AK_unused
VD0=$(cast call "$VDEBT" "balanceOf(address)(uint256)" "$BOB" --rpc-url "$B" | awk '{print $1}')

echo "== dividend"
RT=$(( $(now "$B") + LEAD )); PT=$(( RT + PAYLAG ))
DECL=$(tb "$ISS" "declareDividend(uint256,uint256,uint256)" "$APS" "$RT" "$PT")
AID=$(cast receipt "$DECL" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
echo "declared dividend $AID: 0.5 kUSD/share, record $RT, pay $PT ($DECL)"
while [ "$(now "$B")" -lt $((RT - 10)) ]; do pause 2; done
ABR=$(txk "$AK" "$B" "$BB" "bridge(uint256,uint256,address)" 100$E18 1301 "$ALICE"); unset AK
ABR_TS=$(cast block "$(cast receipt "$ABR" blockNumber --rpc-url "$B")" -f timestamp --rpc-url "$B")
echo "alice bridges 100 to Unichain at $ABR_TS (record time $RT): $ABR"
[ "$ABR_TS" -le "$RT" ] || { echo "alice's burn landed after the record time; rerun with a larger LEAD" >&2; exit 1; }
wait_state "$AID" 5 2400

# naive snapshot: Alice's raw balance on both chains at the record time
NAIVE_A_BASE=$(cb "$SB" "rawBalanceAt(address,uint256)(uint256)" "$ALICE" "$RT"); NAIVE_A_UNI=$(cu "$SU" "rawBalanceAt(address,uint256)(uint256)" "$ALICE" "$RT")
NAIVE_A_PAY=$(( (NAIVE_A_BASE + NAIVE_A_UNI) / 1000000000000 * APS / 1000000 ))
ent() { cast call "$1" "entitlement(uint256,address)(uint256)" "$AID" "$2" --rpc-url "$3" | awk '{print $1}'; }
VD1=$(cast call "$VDEBT" "balanceOf(address)(uint256)" "$BOB" --rpc-url "$B" | awk '{print $1}')
PAIDT=$(cast keccak 'Paid(uint256,address,uint256,uint256)')
find_pay() { # rpc payout fromBlock chunk
  local head s e h=""; head=$(cast block-number --rpc-url "$1"); s=$3
  while [ -z "$h" ] && [ "$s" -le "$head" ]; do e=$((s + $4 - 1)); [ "$e" -gt "$head" ] && e=$head
    h=$(cast logs --from-block "$s" --to-block "$e" --address "$2" "$PAIDT" "$(printf '0x%064x' "$AID")" --rpc-url "$1" --json 2>/dev/null | python -c "import sys,json;L=json.load(sys.stdin);print(L[0]['transactionHash'] if isinstance(L,list) and L else '')"); s=$((e + 1)); done
  echo "$h"
}
PAYB=$(find_pay "$B" "$PB" "$(cast receipt "$DECL" blockNumber --rpc-url "$B")" 200); PAYU=$(find_pay "$U" "$PU" "$U0" 1000)
REPAY=$(cast receipt "$PAYB" --rpc-url "$B" --json | python -c "
import sys,json
t='$(cast keccak 'Repay(address,address,address,uint256,bool)')'
print(sum(int(l['data'][2:66],16) for l in json.load(sys.stdin)['logs'] if l['topics'][0]==t and l['address'].lower()=='$AAVE'.lower()))")
C1=$(txk "$EK" "$B" "$LINK" "commitClaim(uint256,bytes32)" "$GID" "$(cast keccak "$(cast abi-encode 'f(bytes32,address)' "$CODE" "$EZRA")")"); pause 4
C2=$(txk "$EK" "$B" "$LINK" "claim(uint256,bytes32)" "$GID" "$CODE"); unset EK; echo "ezra claims the gift $C2"
EXD=$(python - <<PY
import json,subprocess
out=[]
for rpc,pool,frm,chunk in (("$B","$POOLB",$B0,200),("$U","$POOLU",$U0,1000)):
    head=int(subprocess.check_output(["cast","block-number","--rpc-url",rpc],text=True)); s=frm
    t=subprocess.check_output(["cast","keccak","ExDividend(uint256,uint256,uint256,uint256)"],text=True).strip()
    while s<=head:
        e=min(s+chunk-1,head)
        r=subprocess.run(["cast","logs","--from-block",str(s),"--to-block",str(e),"--address",pool,t,"--rpc-url",rpc,"--json"],capture_output=True,text=True)
        try: L=json.loads(r.stdout)
        except Exception: L=[]
        for l in (L if isinstance(L,list) else []):
            d=l["data"][2:]; w=[int(d[i:i+64],16) for i in range(0,len(d),64)]
            out.append(dict(pool=pool,tx=l["transactionHash"],actionId=int(l["topics"][1],16),amountPerShare=w[0],cashRemoved=w[1],priceAfter=w[2]))
        s=e+1
print(json.dumps(out))
PY
)
echo "ex-dividend: $EXD"
PEOPLE=$(python - <<PY
import json
print(json.dumps({
 "alice":{"naiveSnapshotRaw":{"base":"$NAIVE_A_BASE","unichain":"$NAIVE_A_UNI"},"naivePays":"$NAIVE_A_PAY","karryrEntitlementUni":"$(ent "$PU" "$ALICE" "$U")","received":"$(cu "$KU" "balanceOf(address)(uint256)" "$ALICE")"},
 "bob":{"entitlement":"$(ent "$PB" "$BOB" "$B")","lendingContractEntitlement":"$(ent "$PB" "$LB" "$B")","aaveVariableDebtBefore":"$VD0","aaveVariableDebtAfter":"$VD1","aaveRepayInPayTx":"$REPAY"},
 "dami":{"entitlement":"$(ent "$PB" "$DAMI" "$B")","vestingContractEntitlement":"$(ent "$PB" "$VEST" "$B")","received":"$(cb "$KB" "balanceOf(address)(uint256)" "$DAMI")"},
 "ezra":{"heldEntitlement":"$(ent "$PB" "$HELD" "$B")","receivedAfterClaim":"$(cb "$KB" "balanceOf(address)(uint256)" "$EZRA")","sharesAfterClaim":"$(cb "$SB" "rawBalanceOf(address)(uint256)" "$EZRA")"}}))
PY
)
echo "people: $PEOPLE"

echo "== split (Chidi)"
IC=$(tb "$SB" "issue(address,uint256)" "$CHIDI" 200$E18)
txk "$CK" "$B" "$SB" "approve(address,uint256)" "$LB" 100$E18 > /dev/null; txk "$CK" "$B" "$SB" "approve(address,uint256)" "$NAIVE" 100$E18 > /dev/null
CD1=$(txk "$CK" "$B" "$LB" "deposit(uint256)" 100$E18); CD2=$(txk "$CK" "$B" "$NAIVE" "deposit(uint256)" 100$E18)
CB1=$(txk "$CK" "$B" "$LB" "borrow(uint256)" 4000000000); CB2=$(txk "$CK" "$B" "$NAIVE" "borrow(uint256)" 4000000000); unset CK
V0K=$(cb "$LB" "collateralValue(address)(uint256)" "$CHIDI"); V0N=$(cb "$NAIVE" "collateralValue(address)(uint256)" "$CHIDI")
EFF=$(( $(now "$B") + 90 ))
SPL=$(tb "$ISS" "declareSplit(uint256,uint256,uint256)" 10 1 "$EFF")
SID=$(cast receipt "$SPL" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
echo "declared split $SID 10-for-1 effective $EFF ($SPL)"
end=$((SECONDS + 2400)); SST=0
while [ $SECONDS -lt $end ]; do SST=$(cast call "$REG" "splits(uint256)(uint8,uint8,uint64,uint64,uint64)" "$SID" --rpc-url "$L" | awk 'NR==1'); [ "$SST" -ge 6 ] && break; pause 8; done
[ "$SST" = 6 ] || { echo "split not done ($SST)" >&2; exit 1; }
V1K=$(cb "$LB" "collateralValue(address)(uint256)" "$CHIDI"); V1N=$(cb "$NAIVE" "collateralValue(address)(uint256)" "$CHIDI")
tb "$KB" "mint(address,uint256)" "$ME" 4000000000 > /dev/null; tb "$KB" "approve(address,uint256)" "$NAIVE" 4000000000 > /dev/null
NLIQ=$(tb "$NAIVE" "liquidate(address)" "$CHIDI"); echo "naive market liquidates chidi $NLIQ"
KLIQ=$(cast call "$LB" "liquidate(address)" "$CHIDI" --from "$ME" --rpc-url "$B" 2>&1 | grep -o '0x[0-9a-f]\{8\}' | awk 'NR==1' || true)
echo "KARRYR liquidate(chidi) reverts with $KLIQ (Healthy() = $(cast sig 'Healthy()'))"

echo "== ledger"
lj() { cast logs --from-block "$L0" --to-block latest --address "$REG" "$(cast keccak "$1")" --rpc-url "$L" --json 2>/dev/null || echo '[]'; }
INV=$(lj "Invariant(uint256,int256,int256,int256,int256,bool)" | python -c "
import sys,json
def s(h):
  v=int(h,16); return v-(1<<256) if v>=1<<255 else v
out=[]
for l in json.load(sys.stdin):
  d=l['data'][2:]; w=[d[i:i+64] for i in range(0,len(d),64)]
  out.append(dict(tx=l['transactionHash'],actionId=int(l['topics'][1],16),supplyBase=str(s(w[0])),supplyUni=str(s(w[1])),inTransit=str(s(w[2])),total=str(s(w[3])),holds=int(w[4],16)==1))
print(json.dumps(out))")
BAL=$(lj "DividendBalance(uint256,int256,int256,int256,int256)" | python -c "
import sys,json
def s(h):
  v=int(h,16); return v-(1<<256) if v>=1<<255 else v
print(json.dumps([dict(tx=l['transactionHash'],actionId=int(l['topics'][1],16),total=str(s(l['data'][2:66])),allocated=str(s(l['data'][66:130])),withheld=str(s(l['data'][130:194])),residual=str(s(l['data'][194:258]))) for l in json.load(sys.stdin)]))")
DST=$(lj "DividendState(uint256,uint8)" | python -c "import sys,json;print(json.dumps([dict(tx=l['transactionHash'],actionId=int(l['topics'][1],16),state=int(l['data'],16)) for l in json.load(sys.stdin)]))")
SST=$(lj "SplitState(uint256,uint8)" | python -c "import sys,json;print(json.dumps([dict(tx=l['transactionHash'],actionId=int(l['topics'][1],16),state=int(l['data'],16)) for l in json.load(sys.stdin)]))")
HOLDS=$(cast call "$REG" "invariantHolds()(bool)" --rpc-url "$L")
echo "invariant events: $INV"; echo "dividend balance: $BAL"; echo "invariantHolds now: $HOLDS"

OUT=evidence/demo-five-$RT.json
cat > "$OUT" <<JSON
{"scenario":"demo-five-people","deployment":"$J","dividendId":$AID,"splitId":$SID,"amountPerShare":$APS,"recordTime":$RT,"payTime":$PT,"wallClockSeconds":$(( $(date +%s) - T_START )),
 "addresses":{"alice":"$ALICE","bob":"$BOB","dami":"$DAMI","ezra":"$EZRA","chidi":"$CHIDI","giftHeld":"$HELD","register":"$REG"},
 "txs":{"poolSeedBase":"$LIQB","poolSeedUni":"$LIQU","poolSeedBridge":"$SEEDB","issueAlice":"$IA","issueBob":"$IB","bobAaveSupply":"$S1","bobAaveBorrow":"$BR","bobDeposit":"$DEP","bobMandate":"$MAND",
   "damiGrant":"$GRANT","ezraGift":"$GIFT","declareDividend":"$DECL","aliceBridge":"$ABR","payBase":"$PAYB","payUni":"$PAYU","ezraCommit":"$C1","ezraClaim":"$C2",
   "issueChidi":"$IC","chidiDepositKarryr":"$CD1","chidiDepositNaive":"$CD2","chidiBorrowKarryr":"$CB1","chidiBorrowNaive":"$CB2","declareSplit":"$SPL","naiveLiquidation":"$NLIQ"},
 "aliceBridgeTime":$ABR_TS,
 "people":$PEOPLE,
 "chidi":{"karryrCollateralValueBefore":"$V0K","karryrCollateralValueAfter":"$V1K","naiveCollateralValueBefore":"$V0N","naiveCollateralValueAfter":"$V1N","karryrLiquidateRevert":"$KLIQ"},
 "exDividend":$EXD,
 "ledger":{"invariant":$INV,"dividendBalance":$BAL,"dividendStates":$DST,"splitStates":$SST,"invariantHoldsAtEnd":$HOLDS}}
JSON
echo "wrote $OUT"
