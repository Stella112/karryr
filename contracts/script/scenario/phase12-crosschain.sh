#!/usr/bin/env bash
# v12 live run: one dividend proving
#   - cross-chain mandate: Bob holds kAAPL on UNICHAIN, has real Aave v3 USDC debt on BASE, opts in to the relay and
#     sets a 100%-repay mandate on Base -> his Unichain dividend is RESERVED in the relay, executed on Base from the
#     inbox float (Aave Repay), and CONSUMED on Unichain. Nobody acts after the declaration.
#   - escrow: the deployer escrows 40 kAAPL for Dami with income to Dami -> Dami paid, the escrow contract not.
#   - claims destination: the deployer sends its own dividend to a separate address (setPayTo).
#   - settlement conservation on both Payouts after payment.
# Generated keys live only in memory. Writes evidence/phase12-crosschain-<rt>.json.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
cast() {
  local out rc n
  for n in 1 2 3 4 5 6; do
    out=$(command cast "$@" 2>&1); rc=$?
    if [ $rc -eq 0 ]; then printf '%s\n' "$out"; return 0; fi
    echo "$out" | grep -qiE "HTTP request failed|error sending request|dns error|timed out|connection|stream error|fork endpoint|null response|502|503|504|429|nonce too low" || { printf '%s\n' "$out" >&2; return $rc; }
    sleep $((n * 3))
  done
  printf '%s\n' "$out" >&2; return $rc
}
K=$DEPLOYER_PRIVATE_KEY; ME=$DEPLOYER_ADDRESS; B=$BASE_SEPOLIA_RPC; U=$UNICHAIN_SEPOLIA_RPC; L=$LASNA_RPC
J=evidence/deploy-phase12.json
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); ISS=$(j "['issuer']['address']")
SB=$(j "['baseSepolia']['stock']"); BB=$(j "['baseSepolia']['bridge']"); KB=$(j "['baseSepolia']['kusd']"); PB=$(j "['baseSepolia']['payout']")
KU=$(j "['unichainSepolia']['kusd']"); PU=$(j "['unichainSepolia']['payout']"); SU=$(j "['unichainSepolia']['stock']")
MND=$(j "['mandates']['address']"); RTR=$(j "['mandates']['router']")
RELAY=$(j "['crossChain']['relay']"); INBOX=$(j "['crossChain']['inbox']"); AGENT=$(j "['crossChain']['agent']"); ESC=$(j "['escrow']['address']")
AAVE=0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27; USDC=0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f
USDT=0x0a215D8ba66387DCA84B284D18c3B4ec3de6E54a; FAUCET=0xD9145b5F45Ad4519c7ACcD6E0A4A82e83bB8A6Dc
VDEBT=0xfb3e85601b7feb3691bbb8779ef0e1069e347204
E18=000000000000000000
DIVSIG="divs(uint256)(uint8,uint8,uint256,uint256,uint256,int256,int256,int256,int256,uint256)"
txk() { local key=$1 rpc=$2; shift 2; local out; out=$(cast send "$@" --private-key "$key" --rpc-url "$rpc"); echo "$out" | grep -q '^status *1' || { echo "FAILED: $out" >&2; exit 1; }; echo "$out" | awk '/^transactionHash/{print $2}'; }
tb() { txk "$K" "$B" "$@"; }
tu() { txk "$K" "$U" "$@"; }
now() { cast block latest -f timestamp --rpc-url "$1"; }
cb() { cast call "$@" --rpc-url "$B" | awk '{print $1}'; }
cu() { cast call "$@" --rpc-url "$U" | awk '{print $1}'; }
pause() { timeout "$1" tail -f /dev/null || true; }
newkey() { cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'],d['private_key'])"; }
read -r BOB BK <<< "$(newkey)"; DAMI=$(newkey | awk '{print $1}'); COLD=$(newkey | awk '{print $1}')
echo "bob=$BOB dami=$DAMI deployer cold wallet=$COLD (keys in memory only)"

echo "== Bob: Aave debt on Base, shares on Unichain"
tb "$BOB" --value 0.0006ether > /dev/null; tu "$BOB" --value 0.0003ether > /dev/null
tb "$FAUCET" "mint(address,address,uint256)" "$USDT" "$BOB" 300000000 > /dev/null
txk "$BK" "$B" "$USDT" "approve(address,uint256)" "$AAVE" 300000000 > /dev/null
txk "$BK" "$B" "$AAVE" "supply(address,uint256,address,uint16)" "$USDT" 300000000 "$BOB" 0 > /dev/null
BORROW=$(txk "$BK" "$B" "$AAVE" "borrow(address,uint256,uint256,uint16,address)" "$USDC" 100000000 2 0 "$BOB"); echo "bob borrows 100 USDC on Aave (Base) $BORROW"
MAND=$(txk "$BK" "$B" "$MND" "setMandate(uint16,uint16,uint16,address)" 10000 0 0 0x0000000000000000000000000000000000000000); echo "bob mandate on Base: 100% repay $MAND"
OPT=$(txk "$BK" "$U" "$RELAY" "setRemote(bool)" true); echo "bob opts in to cross-chain mandates on Unichain $OPT"
[ "$(cb "$RTR" "float()(uint256)")" -ge 1000000000 ] || tb "$FAUCET" "mint(address,address,uint256)" "$USDC" "$RTR" 10000000000 > /dev/null
ISSUE=$(tb "$SB" "issue(address,uint256)" "$ME" 260$E18); echo "issue 260 to the deployer $ISSUE"
BR=$(tb "$BB" "bridge(uint256,uint256,address)" 100$E18 1301 "$BOB"); echo "bridge 100 to Bob on Unichain $BR"
end=$((SECONDS + 1800)); while [ $SECONDS -lt $end ] && [ "$(cu "$SU" "rawBalanceOf(address)(uint256)" "$BOB")" = 0 ]; do pause 10; done
[ "$(cu "$SU" "rawBalanceOf(address)(uint256)" "$BOB")" != 0 ] || { echo "Bob's mint never landed" >&2; exit 1; }
echo "bob holds 100 on Unichain"

echo "== escrow + claims destination"
tb "$SB" "approve(address,uint256)" "$ESC" 40$E18 > /dev/null
ESCR=$(tb "$ESC" "create(address,uint256,address,bool,uint64)" "$DAMI" 40$E18 "$ME" true $(( $(now "$B") + 2592000 ))); echo "deployer escrows 40 for Dami (income to Dami) $ESCR"
PAYTO=$(tb "$PB" "setPayTo(address)" "$COLD"); echo "deployer's Base dividends go to its cold wallet $PAYTO"
VD0=$(cb "$VDEBT" "balanceOf(address)(uint256)" "$BOB")

echo "== dividend"
RT=$(( $(now "$B") + 90 )); PT=$(( RT + 60 ))
DECL=$(tb "$ISS" "declareDividend(uint256,uint256,uint256)" 500000 "$RT" "$PT")
AID=$(cast receipt "$DECL" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
echo "declared dividend $AID (0.5 kUSD/share) record $RT pay $PT $DECL — no more transactions from anyone"
end=$((SECONDS + 2400)); ST=0; LAST=-1
while [ $SECONDS -lt $end ]; do ST=$(cast call "$REG" "$DIVSIG" "$AID" --rpc-url "$L" | awk 'NR==1'); [ "$ST" != "$LAST" ] && echo "  lasna t=$(now "$L") dividend state=$ST"; LAST=$ST; [ "$ST" -ge 5 ] && break; pause 10; done
[ "$ST" = 5 ] || { echo "dividend not closed ($ST)" >&2; exit 1; }
REF=$(cast call "$RELAY" "refOf(uint256,address)(bytes32)" "$AID" "$BOB" --rpc-url "$U")
end=$((SECONDS + 2400)); RS=0
while [ $SECONDS -lt $end ]; do RS=$(cast call "$RELAY" "recs(bytes32)(address,uint128,uint8)" "$REF" --rpc-url "$U" | awk 'NR==3'); echo "  relay ref state=$RS (1 reserved, 2 consumed, 3 cancelled)"; [ "$RS" -ge 2 ] && break; pause 15; done
VD1=$(cb "$VDEBT" "balanceOf(address)(uint256)" "$BOB")
lg() { cast logs --from-block "$4" --to-block latest --address "$2" "$(cast keccak "$3")" "$REF" --rpc-url "$1" --json 2>/dev/null | python -c "import sys,json
try:
  L=json.load(sys.stdin);print(L[0]['transactionHash'] if L else '')
except Exception: print('')"; }
U0=$(( $(cast block-number --rpc-url "$U") - 3000 )); B0=$(( $(cast block-number --rpc-url "$B") - 1500 ))
RES_TX=$(lg "$U" "$RELAY" "Reserved(bytes32,uint256,address,uint256,uint256)" $U0); CONS_TX=$(lg "$U" "$RELAY" "Consumed(bytes32,address,uint256)" $U0)
EXE_TX=""; s=$B0; h=$(cast block-number --rpc-url "$B"); while [ -z "$EXE_TX" ] && [ $s -le $h ]; do EXE_TX=$(cast logs --from-block $s --to-block $((s+199)) --address "$INBOX" "$(cast keccak 'Executed(bytes32,address,uint256)')" "$REF" --rpc-url "$B" --json 2>/dev/null | python -c "import sys,json
try:
  L=json.load(sys.stdin);print(L[0]['transactionHash'] if L else '')
except Exception: print('')"); s=$((s+200)); done
settle() { cast call "$1" "settlement(uint256)(uint256,uint256,uint256,bool)" "$AID" --rpc-url "$2" | awk '{print $1}' | tr '\n' ' '; }
R=$(python - <<PY
import json
print(json.dumps({
 "bob": {"uniEntitlement": "$(cu "$PU" "entitlement(uint256,address)(uint256)" "$AID" "$BOB")", "relayRef": "$REF", "relayState": $RS,
         "reservedTx": "$RES_TX", "inboxExecutedTx": "$EXE_TX", "consumedTx": "$CONS_TX",
         "aaveVariableDebtBefore": "$VD0", "aaveVariableDebtAfter": "$VD1", "bobKusdOnUnichain": "$(cu "$KU" "balanceOf(address)(uint256)" "$BOB")",
         "inboxStatus": "$(cb "$INBOX" "status(bytes32)(uint8)" "$REF")", "relayFloat": "$(cu "$RELAY" "float()(uint256)")"},
 "dami": {"entitlement": "$(cb "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$DAMI")", "received": "$(cb "$KB" "balanceOf(address)(uint256)" "$DAMI")",
          "escrowContractEntitlement": "$(cb "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$ESC")"},
 "deployer": {"entitlement": "$(cb "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$ME")", "coldWalletReceived": "$(cb "$KB" "balanceOf(address)(uint256)" "$COLD")"},
 "settlementBase": "$(settle "$PB" "$B")", "settlementUni": "$(settle "$PU" "$U")"}, indent=1))
PY
)
echo "$R"
python - <<PY
import json
r=json.loads('''$R''')
out={"scenario":"v12-crosschain-mandate-escrow-claims","deployment":"$J","dividendId":$AID,"recordTime":$RT,"payTime":$PT,
 "addresses":{"bob":"$BOB","dami":"$DAMI","coldWallet":"$COLD","relay":"$RELAY","inbox":"$INBOX","agent":"$AGENT","escrow":"$ESC"},
 "txs":{"bobBorrow":"$BORROW","bobMandate":"$MAND","bobOptIn":"$OPT","issue":"$ISSUE","bridgeToBob":"$BR","escrowCreate":"$ESCR","setPayTo":"$PAYTO","declare":"$DECL"},
 "result":r}
json.dump(out,open("evidence/phase12-crosschain-$RT.json","w"),indent=1)
print("wrote evidence/phase12-crosschain-$RT.json")
PY
