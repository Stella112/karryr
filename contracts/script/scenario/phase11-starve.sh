#!/usr/bin/env bash
# Live reproduction of dropped events: the v11 Register is deployed with a tiny balance; this script issues and
# bridges until it is in debt, then bridges 3 more transfers WHILE it is in debt (their events are dropped by
# Reactive), then pays the debt. It records which transfers the Register never saw. Recovery is the next step
# (contracts/script/recovery/recover.py). Writes evidence/starve-<time>.json.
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
K=$DEPLOYER_PRIVATE_KEY; ME=$DEPLOYER_ADDRESS; B=$BASE_SEPOLIA_RPC; L=$LASNA_RPC
J=evidence/deploy-phase11.json
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); SB=$(j "['baseSepolia']['stock']"); BB=$(j "['baseSepolia']['bridge']")
SYS=0x8888888888888888888888888888888888888888
E18=000000000000000000
tx() { local out; out=$(cast send "$@" --private-key "$K" --rpc-url "$B"); echo "$out" | grep -q '^status *1' || { echo "FAILED: $out" >&2; exit 1; }; echo "$out" | awk '/^transactionHash/{print $2}'; }
debt() { cast call $SYS "debt(address)(uint256)" "$REG" --rpc-url "$L" | awk '{print $1}'; }
pause() { timeout "$1" tail -f /dev/null || true; }

ISS=$(tx "$SB" "issue(address,uint256)" "$ME" 100$E18); echo "issue 100 $ISS"
WARM=()
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  [ "$(debt)" != 0 ] && break
  WARM+=("$(tx "$BB" "bridge(uint256,uint256,address)" 1$E18 1301 "$ME")"); echo "warm-up bridge $i ${WARM[-1]} debt=$(debt)"
  pause 10
done
end=$((SECONDS + 900)); while [ $SECONDS -lt $end ] && [ "$(debt)" = 0 ]; do pause 15; echo "debt $(debt)"; done
D1=$(debt); [ "$D1" != 0 ] || { echo "Register never ran into debt" >&2; exit 1; }
echo "Register in debt: $D1"
LOST=()
for i in 1 2 3; do LOST+=("$(tx "$BB" "bridge(uint256,uint256,address)" 2$E18 1301 "$ME")"); echo "bridge while in debt $i ${LOST[-1]}"; done
LOSTIDS=()
for h in "${LOST[@]}"; do LOSTIDS+=("$(cast receipt "$h" --rpc-url "$B" --json | python -c "
import sys,json;r=json.load(sys.stdin);t='$(cast keccak 'BridgeBurn(bytes32,address,address,uint256,uint256,uint256,uint256)')'
print(next(l['topics'][1] for l in r['logs'] if l['topics'][0]==t))")"); done
pause 60
PAY=$(cast send $SYS "depositTo(address)" "$REG" --value 2ether --legacy --gas-price 110gwei --gas-limit 200000 --private-key "$K" --rpc-url "$L" | awk '/^transactionHash/{print $2}')
echo "debt paid $PAY; debt now $(debt)"
pause 120
SEEN=()
for id in "${LOSTIDS[@]}"; do SEEN+=("$(cast call "$REG" 'xfers(bytes32)(uint256,uint256,address,address,uint256,uint256,uint256,bool,bool,bool)' "$id" --rpc-url "$L" | sed -n 8p)"); done
echo "burnSeen for the 3 transfers made during the debt (2 min after paying it): ${SEEN[*]}"
MIR=$(cast call "$REG" "supply(uint256)(int256)" 84532 --rpc-url "$L" | awk '{print $1}'); CH=$(cast call "$SB" "rawTotalSupply()(uint256)" --rpc-url "$B" | awk '{print $1}')
echo "Base supply: Register mirror $MIR, chain $CH"
T=$(date +%s)
python - <<PY
import json
json.dump({"scenario":"starve-register-drop-events","deployment":"$J","register":"$REG","issueTx":"$ISS",
 "warmupBridgeTxs":"${WARM[*]}".split(),"debtWhenBridging":"$D1","bridgesWhileInDebt":"${LOST[*]}".split(),"transferIds":"${LOSTIDS[*]}".split(),
 "debtPaidTx":"$PAY","burnSeenAfterPaying":"${SEEN[*]}".split(),"baseSupplyMirror":"$MIR","baseSupplyChain":"$CH"},
 open("evidence/starve-$T.json","w"),indent=1)
print("wrote evidence/starve-$T.json")
PY
