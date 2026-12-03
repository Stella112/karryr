#!/usr/bin/env bash
# Phase 7 gate (KARRYR Rights adapters + Claims): each custody type pays the right beneficiary; selling after the
# record date keeps the claim.
#   Vesting: deployer grants Dami 80 kAAPL (cliff 30 d, 1 y) -> dividend to Dami, not the vesting contract.
#   Claim link: deployer gifts 40 kAAPL behind a secret code -> dividend held in the link; Ezra later commits and
#   claims (later block) and receives the shares and the held dividend.
#   Vault: Fay deposits 60, gives 20 vault shares to Gus before the record date -> 40 / 20 pro rata.
#   Claims: Hana holds 50 and sells all to a buyer after the record date -> Hana keeps her claim, buyer has none.
#   Payment is the Register's pay-time command (no pushPay).
# Generated keys (Ezra, Fay, Hana) live only in this process's memory. Writes evidence/phase7-rights-<rt>.json.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
K=$DEPLOYER_PRIVATE_KEY; ME=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; L=$LASNA_RPC
J=evidence/deploy-phase7.json
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); ISS=$(j "['issuer']['address']")
SB=$(j "['baseSepolia']['stock']"); KB=$(j "['baseSepolia']['kusd']"); PB=$(j "['baseSepolia']['payout']")
VEST=$(j "['rights']['vesting']"); LINK=$(j "['rights']['claimLink']"); VAULT=$(j "['rights']['vault']")
APS=${APS:-500000}; LEAD=${LEAD:-75}; PAYLAG=${PAYLAG:-60}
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
newaddr() { newkey | awk '{print $1}'; }

read -r EZRA EZK <<< "$(newkey)"; read -r FAY FAK <<< "$(newkey)"; read -r HANA HAK <<< "$(newkey)"
DAMI=$(newaddr); GUS=$(newaddr); BUYER=$(newaddr)
CODE=0x$(python -c "import secrets;print(secrets.token_hex(32))")
CODEHASH=$(cast keccak "$(cast abi-encode 'f(bytes32)' "$CODE")")
echo "dami=$DAMI ezra=$EZRA fay=$FAY gus=$GUS hana=$HANA buyer=$BUYER (keys in memory only)"
L0=$(cast block-number --rpc-url "$L")

G1=$(tx "$EZRA" --value 0.0003ether); G2=$(tx "$FAY" --value 0.0003ether); G3=$(tx "$HANA" --value 0.0003ether)
echo "gas to ezra/fay/hana $G1 $G2 $G3"
I1=$(tx "$SB" "issue(address,uint256)" "$ME" 120000000000000000000); echo "issue 120 -> deployer $I1"
A1=$(tx "$SB" "approve(address,uint256)" "$VEST" 80000000000000000000)
A2=$(tx "$SB" "approve(address,uint256)" "$LINK" 40000000000000000000)
START=$(now "$B")
GRANT=$(tx "$VEST" "grant(address,uint256,uint64,uint64,uint64)" "$DAMI" 80000000000000000000 "$START" 2592000 31536000); echo "grant 80 -> dami (cliff 30 d, 1 y) $GRANT"
GIFT=$(tx "$LINK" "create(uint256,bytes32)" 40000000000000000000 "$CODEHASH"); echo "gift 40 behind a code $GIFT"
GID=$(( $(cb "$LINK" "giftCount()(uint256)") - 1 ))
HELD=$(cast call "$LINK" "gifts(uint256)(address,uint128,bytes32,address,address,uint256,bool)" "$GID" --rpc-url "$B" | sed -n 4p)
echo "gift $GID held beneficiary $HELD"
I2=$(tx "$SB" "issue(address,uint256)" "$FAY" 60000000000000000000)
F1=$(txk "$FAK" "$SB" "approve(address,uint256)" "$VAULT" 60000000000000000000)
F2=$(txk "$FAK" "$VAULT" "deposit(uint256)" 60000000000000000000); echo "fay deposits 60 into the vault $F2"
F3=$(txk "$FAK" "$VAULT" "transfer(address,uint256)" "$GUS" 20000000000000000000); echo "fay gives 20 vault shares to gus $F3"
unset FAK
I3=$(tx "$SB" "issue(address,uint256)" "$HANA" 50000000000000000000); echo "issue 50 -> hana $I3"

RT=$(( $(now "$B") + LEAD )); PT=$(( RT + PAYLAG ))
DECL=$(tx "$ISS" "declareDividend(uint256,uint256,uint256)" "$APS" "$RT" "$PT")
AID=$(cast receipt "$DECL" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
echo "declared action $AID rt $RT pt $PT ($DECL)"

while [ "$(now "$B")" -le $((RT + 3)) ]; do pause 2; done
SELL=$(txk "$HAK" "$SB" "transferRaw(address,uint256)" "$BUYER" 50000000000000000000)
SELL_TS=$(cast block "$(cast receipt "$SELL" blockNumber --rpc-url "$B")" -f timestamp --rpc-url "$B")
echo "hana sells all 50 to buyer after the record date: $SELL at $SELL_TS (rt+$((SELL_TS - RT)))"
unset HAK

state() { cast call "$REG" "$DIVSIG" "$AID" --rpc-url "$L" | head -1; }
END=$((SECONDS + 600)); ST=0; LAST=-1
while [ $SECONDS -lt $END ]; do
  ST=$(state); [ "$ST" != "$LAST" ] && echo "lasna t=$(now "$L") state=$ST"; LAST=$ST
  [ "$ST" -ge 5 ] && break
  pause 8
done
[ "$ST" = 5 ] || { echo "dividend not closed (state $ST)" >&2; exit 1; }

ent() { cb "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$1"; }
kusd() { cb "$KB" "balanceOf(address)(uint256)" "$1"; }
HELDCASH=$(cast call "$LINK" "gifts(uint256)(address,uint128,bytes32,address,address,uint256,bool)" "$GID" --rpc-url "$B" | sed -n 6p | awk '{print $1}')
echo "held in the claim link for gift $GID: $HELDCASH"

C1=$(txk "$EZK" "$LINK" "commitClaim(uint256,bytes32)" "$GID" "$(cast keccak "$(cast abi-encode 'f(bytes32,address)' "$CODE" "$EZRA")")"); echo "ezra commits $C1"
pause 4
C2=$(txk "$EZK" "$LINK" "claim(uint256,bytes32)" "$GID" "$CODE"); echo "ezra claims $C2"
unset EZK

CLAIM_HANA=$(cast call "$PB" "claimOf(uint256,address)(uint256,uint256,bool)" "$AID" "$HANA" --rpc-url "$B" | awk '{print $1}' | tr '\n' ' ')
CLAIM_BUYER=$(cast call "$PB" "claimOf(uint256,address)(uint256,uint256,bool)" "$AID" "$BUYER" --rpc-url "$B" | awk '{print $1}' | tr '\n' ' ')
RES=$(python - <<PY
import json
print(json.dumps({
 "entitlements":{"dami":"$(ent "$DAMI")","giftHeld":"$(ent "$HELD")","fay":"$(ent "$FAY")","gus":"$(ent "$GUS")","hana":"$(ent "$HANA")","buyer":"$(ent "$BUYER")",
   "vestingContract":"$(ent "$VEST")","claimLinkContract":"$(ent "$LINK")","vaultContract":"$(ent "$VAULT")"},
 "kusdReceived":{"dami":"$(kusd "$DAMI")","ezra":"$(kusd "$EZRA")","fay":"$(kusd "$FAY")","gus":"$(kusd "$GUS")","hana":"$(kusd "$HANA")","buyer":"$(kusd "$BUYER")",
   "vestingContract":"$(kusd "$VEST")","vaultContract":"$(kusd "$VAULT")","claimLinkAfterClaim":"$(kusd "$LINK")"},
 "ezraShares":"$(cb "$SB" "rawBalanceOf(address)(uint256)" "$EZRA")",
 "claimOfHana":"$CLAIM_HANA","claimOfBuyer":"$CLAIM_BUYER"}))
PY
)
echo "$RES"
lj() { cast logs --from-block "$L0" --to-block latest --address "$REG" "$(cast keccak "$1")" "$(printf '0x%064x' "$AID")" --rpc-url "$L" --json; }
STATES=$(lj "DividendState(uint256,uint8)" | python -c "
import sys,json
print(json.dumps([{'tx':l['transactionHash'],'state':int(l['data'],16)} for l in json.load(sys.stdin)]))")
BAL=$(lj "DividendBalance(uint256,int256,int256,int256,int256)" | python -c "
import sys,json
def s(h):
  v=int(h,16); return v-(1<<256) if v>=1<<255 else v
out=[]
for l in json.load(sys.stdin):
  d=l['data'][2:]; w=[d[i:i+64] for i in range(0,len(d),64)]
  out.append({'tx':l['transactionHash'],'total':str(s(w[0])),'allocated':str(s(w[1])),'withheld':str(s(w[2])),'residual':str(s(w[3]))})
print(json.dumps(out))")
echo "states: $STATES"; echo "balance: $BAL"

OUT=evidence/phase7-rights-$RT.json
cat > "$OUT" <<JSON
{"scenario":"phase7-rights-adapters-and-claims","actionId":$AID,"amountPerShare":$APS,"recordTime":$RT,"payTime":$PT,
 "addresses":{"deployer":"$ME","dami":"$DAMI","ezra":"$EZRA","fay":"$FAY","gus":"$GUS","hana":"$HANA","buyer":"$BUYER",
   "vesting":"$VEST","claimLink":"$LINK","vault":"$VAULT","giftHeldBeneficiary":"$HELD","payout":"$PB"},
 "txs":{"issueDeployer":"$I1","grant":"$GRANT","gift":"$GIFT","issueFay":"$I2","fayVaultDeposit":"$F2","fayToGusVaultShares":"$F3",
   "issueHana":"$I3","declare":"$DECL","hanaSellsAfterRecordDate":"$SELL","ezraCommit":"$C1","ezraClaim":"$C2"},
 "hanaSellTime":$SELL_TS,"giftHeldCashBeforeClaim":"$HELDCASH",
 "result":$RES,
 "reactive":{"states":$STATES,"dividendBalance":$BAL}}
JSON
echo "wrote $OUT"
