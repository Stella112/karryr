#!/usr/bin/env bash
# KARRYR Guard live drill. Exploits the deliberately vulnerable KarryrDrillVault on Base (drains its kUSD with no
# payment behind it) and measures how long until KarryrGuard (Lasna) has frozen the dividend payouts on BOTH Base and
# Unichain through KarryrGuardGate. Then shows a payout on Unichain is refused (Frozen) while its money stays put.
# RELEASE=1 also has the issuer release both gates afterwards. Every value is read from chain. Keys from .env only.
# Usage (repo root): DEPLOY_JSON=evidence/deploy-asset-kgoog.json ACTION_ID=1 contracts/script/scenario/guard-drill.sh
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
K=$DEPLOYER_PRIVATE_KEY; A=$DEPLOYER_ADDRESS
J=${DEPLOY_JSON:?set DEPLOY_JSON}
AID=${ACTION_ID:-1}
B=$BASE_SEPOLIA_RPC; U=$UNICHAIN_SEPOLIA_RPC; L=$LASNA_RPC
g() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
c() { local n out; for n in 1 2 3 4 5; do out=$(cast "$@" 2>&1) && { echo "$out"; return; }; echo "$out" | grep -qiE "revert|execution reverted" && { echo "$out"; return 1; }; sleep 4; done; echo "$out"; return 1; }

GA=$(g "['guard']['gateBase']"); GB=$(g "['guard']['gateUni']"); GUARD=$(g "['guard']['guard']")
DRILL=$(g "['guard']['drillVault']"); BK=$(g "['baseSepolia']['kusd']")
UP=$(g "['unichainSepolia']['payout']"); UK=$(g "['unichainSepolia']['kusd']")

fa0=$(c call "$GA" "frozen()(bool)" --rpc-url "$B"); fb0=$(c call "$GB" "frozen()(bool)" --rpc-url "$U")
[ "$fa0" = false ] && [ "$fb0" = false ] || { echo "a gate is already frozen (base $fa0, uni $fb0); release first"; exit 1; }
vault0=$(c call "$BK" "balanceOf(address)(uint256)" "$DRILL" --rpc-url "$B" | awk '{print $1}')
uniCash0=$(c call "$UK" "balanceOf(address)(uint256)" "$UP" --rpc-url "$U" | awk '{print $1}')
echo "before: gates open; drill vault $vault0 kUSD units; Unichain payout $uniCash0"

out=$(cast send "$DRILL" "exploit()" --rpc-url "$B" --private-key "$K")
TX=$(echo "$out" | awk '/^transactionHash/{print $2}'); BLK=$(echo "$out" | awk '/^blockNumber/{print $2}')
T0=$(c block "$BLK" --field timestamp --rpc-url "$B")
echo "exploit tx $TX (block $BLK, time $T0)"

fa=false; fb=false; ta=""; tb=""
for i in $(seq 1 90); do
  [ "$fa" = true ] || { fa=$(c call "$GA" "frozen()(bool)" --rpc-url "$B"); [ "$fa" = true ] && ta=$(date +%s); }
  [ "$fb" = true ] || { fb=$(c call "$GB" "frozen()(bool)" --rpc-url "$U"); [ "$fb" = true ] && tb=$(date +%s); }
  [ "$fa" = true ] && [ "$fb" = true ] && break
  sleep 4
done
[ "$fa" = true ] && [ "$fb" = true ] || { echo "not frozen within 6 min (base $fa, uni $fb)"; exit 1; }
fta=$(c call "$GA" "frozenAt()(uint256)" --rpc-url "$B" | awk '{print $1}'); ftb=$(c call "$GB" "frozenAt()(uint256)" --rpc-url "$U" | awk '{print $1}')
echo "frozen: Base at $fta (+$((fta - T0)) s), Unichain at $ftb (+$((ftb - T0)) s)"
# the Frozen events (which tx froze each gate)
# the Frozen events (which tx froze each gate); public RPCs cap eth_getLogs ranges, so search around frozenAt
SIG="Frozen(uint256,address,uint256,uint256,uint8)"
FAB=$(c find-block "$fta" --rpc-url "$B"); FBB=$(c find-block "$ftb" --rpc-url "$U")
FA_TX=$(c logs --address "$GA" --from-block $((FAB - 20)) --to-block $((FAB + 20)) "$SIG" --rpc-url "$B" | awk '/transactionHash/{print $2}' | tail -1)
FB_TX=$(c logs --address "$GB" --from-block $((FBB - 20)) --to-block $((FBB + 20)) "$SIG" --rpc-url "$U" | awk '/transactionHash/{print $2}' | tail -1)

# a payout on Unichain is now refused, and its money has not moved
REFUSED=$(cast call "$UP" "claim(uint256)" "$AID" --from "$A" --rpc-url "$U" 2>&1 | grep -oE "Frozen|0x[0-9a-f]{8}" | head -1 || true)
uniCash1=$(c call "$UK" "balanceOf(address)(uint256)" "$UP" --rpc-url "$U" | awk '{print $1}')
vault1=$(c call "$BK" "balanceOf(address)(uint256)" "$DRILL" --rpc-url "$B" | awk '{print $1}')
echo "Unichain claim($AID) -> $REFUSED; Unichain payout cash $uniCash0 -> $uniCash1; drill vault $vault0 -> $vault1"

RA=""; RB=""
if [ "${RELEASE:-0}" = 1 ]; then
  RA=$(cast send "$GA" "release()" --rpc-url "$B" --private-key "$K" | awk '/^transactionHash/{print $2}')
  RB=$(cast send "$GB" "release()" --rpc-url "$U" --private-key "$K" | awk '/^transactionHash/{print $2}')
  echo "released: $RA $RB"
fi

mkdir -p evidence
OUT=evidence/guard-drill-$T0.json
cat > "$OUT" <<JSON
{"asset":"$(g "['symbol']")","deployment":"$J","guard":"$GUARD","drillVault":"$DRILL",
 "exploit":{"chain":84532,"tx":"$TX","block":$BLK,"time":$T0,"drained":"$vault0"},
 "frozen":{"base":{"gate":"$GA","frozenAt":$fta,"secondsAfterExploit":$((fta - T0)),"tx":"$FA_TX"},
           "unichain":{"gate":"$GB","frozenAt":$ftb,"secondsAfterExploit":$((ftb - T0)),"tx":"$FB_TX"}},
 "unichainClaimWhileFrozen":"$REFUSED","unichainPayoutCash":{"before":"$uniCash0","after":"$uniCash1"},
 "released":{"base":"$RA","unichain":"$RB"}}
JSON
echo "written $OUT"
