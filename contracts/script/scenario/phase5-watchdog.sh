#!/usr/bin/env bash
# Phase 5 gate (Watchdog): a dropped callback is recovered, with no double funding.
#   v5 is deployed with an EMPTY Base Payout reserve (RESERVE_BASE=0), so the first Base fund command really fails
#   on Base (KarryrPayout.InsufficientReserve -> Control reverts -> no Ack). Unichain acks normally.
#   The script then tops up the Base reserve (the "fix") and sends nothing else. KarryrWatchdog sees no Ack within
#   ACK_TIMEOUT and re-sends through the Register with 1.5 x gas; Base funds once and acks; the dividend opens and
#   the Register's pay-time command pays it. Evidence: Funded on Base exactly once, Control.executed, Resend/Resent.
# Writes evidence/phase5-watchdog-<recordTime>.json. Every value is read from chain.
set -euo pipefail
cd "$(dirname "$0")/../../.."
set -a; . <(tr -d '\r' < .env); set +a
K=$DEPLOYER_PRIVATE_KEY; ALICE=$DEPLOYER_ADDRESS
B=$BASE_SEPOLIA_RPC; L=$LASNA_RPC
J=evidence/deploy-phase5.json
j() { python -c "import json;d=json.load(open('$J'));print(d$1)"; }
REG=$(j "['lasna']['register']"); WD=$(j "['lasna']['watchdog']"); ISS=$(j "['issuer']['address']")
SB=$(j "['baseSepolia']['stock']"); PB=$(j "['baseSepolia']['payout']"); KB=$(j "['baseSepolia']['kusd']"); CB=$(j "['baseSepolia']['control']")
APS=${APS:-500000}; LEAD=${LEAD:-60}; PAYLAG=${PAYLAG:-60}; TOPUP=${TOPUP:-1000000000000}
DIVSIG="divs(uint256)(uint8,uint8,uint256,uint256,uint256,int256,int256,int256,int256,uint256)"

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
pause() { timeout "$1" tail -f /dev/null || true; }
state() { cast call "$REG" "$DIVSIG" "$1" --rpc-url "$L" | head -1; }
# Base RPC: eth_getLogs limited to 200 blocks; scan [from, head] in chunks, print matching tx hashes
baselogs() { # address topic0 fromBlock
  local head s e; head=$(cast block-number --rpc-url "$B"); s=$3
  while [ "$s" -le "$head" ]; do
    e=$((s + 199)); [ "$e" -gt "$head" ] && e=$head
    cast logs --from-block "$s" --to-block "$e" --address "$1" "$2" --rpc-url "$B" --json | python -c "
import sys,json
L=json.load(sys.stdin)
for l in (L if isinstance(L,list) else []): print(l['transactionHash'], int(l['blockNumber'],16))"
    s=$((e + 1))
  done
}
lasnalogs() { cast logs --from-block "$L0" --to-block latest --address "$1" "$(cast keccak "$2")" --rpc-url "$L" --json; }

if [ -n "${RESUME_DECL:-}" ]; then
  # Continue an interrupted run (e.g. RPC drop): no transactions are sent.
  DECL_TX=$RESUME_DECL; TOPUP_TX=$RESUME_TOPUP; ISSUE_TX=${RESUME_ISSUE:-}; CAROL_TX=${RESUME_CAROL:-}; CAROL=$RESUME_CAROLADDR
  AID=$(cast receipt "$DECL_TX" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
  B0=$(cast receipt "$DECL_TX" blockNumber --rpc-url "$B")
  read -r RT PT <<< "$(cast call "$REG" "$DIVSIG" "$AID" --rpc-url "$L" | awk 'NR==4||NR==5{print $1}' | tr '\n' ' ')"
  CMD=$(cast call "$REG" "fundCommandId(uint256,uint256)(bytes32)" "$AID" 84532 --rpc-url "$L")
  L0=$(( $(cast block-number --rpc-url "$L") - ${RESUME_LASNA_BACK:-3000} ))
  T_CUT=${RESUME_TCUT:-0}; EXEC1=${RESUME_EXEC1:-false}; ST1=${RESUME_ST1:-2}
  TOPUP_TS=$(cast block "$(cast receipt "$TOPUP_TX" blockNumber --rpc-url "$B")" -f timestamp --rpc-url "$B")
  echo "resuming action $AID rt $RT pt $PT, top-up $TOPUP_TX at $TOPUP_TS"
else
CAROL=$(cast wallet new --json | python -c "import sys,json;d=json.load(sys.stdin)['data'];d=d[0] if isinstance(d,list) else d;print(d['address'])")
L0=$(cast block-number --rpc-url "$L")
echo "base payout reserve at start: $(call "$KB" "balanceOf(address)(uint256)" "$PB") (empty on purpose)"
ISSUE_TX=$(tx "$SB" "issue(address,uint256)" "$ALICE" 1000000000000000000000 --rpc-url "$B"); echo "issue $ISSUE_TX"
CAROL_TX=$(tx "$SB" "transferRaw(address,uint256)" "$CAROL" 200000000000000000000 --rpc-url "$B"); echo "to carol $CAROL_TX"
RT=$(( $(now "$B") + LEAD )); PT=$(( RT + PAYLAG ))
DECL_TX=$(tx "$ISS" "declareDividend(uint256,uint256,uint256)" "$APS" "$RT" "$PT" --rpc-url "$B")
AID=$(cast receipt "$DECL_TX" --rpc-url "$B" --json | python -c "import sys,json;print(int(json.load(sys.stdin)['logs'][0]['topics'][1],16))")
B0=$(cast receipt "$DECL_TX" blockNumber --rpc-url "$B")
CMD=$(cast call "$REG" "fundCommandId(uint256,uint256)(bytes32)" "$AID" 84532 --rpc-url "$L")
echo "declared action $AID rt $RT pt $PT ($DECL_TX); Base fund command $CMD"

END=$((SECONDS + 300))
while [ $SECONDS -lt $END ] && [ "$(state "$AID")" -lt 2 ]; do pause 5; done
[ "$(state "$AID")" = 2 ] || { echo "no cut (state $(state "$AID"))" >&2; exit 1; }
T_CUT=$(now "$L"); echo "cut done on Lasna at $T_CUT; state FUNDING"
pause 30
EXEC1=$(cast call "$CB" "executed(bytes32)(bool)" "$CMD" --rpc-url "$B")
ST1=$(state "$AID")
echo "30 s after cut: Base Control executed=$EXEC1, state=$ST1 (expect false / 2: first fund failed, no Ack)"
[ "$EXEC1" = false ] && [ "$ST1" = 2 ] || { echo "first Base fund did not fail as intended" >&2; exit 1; }
TOPUP_TX=$(tx "$KB" "mint(address,uint256)" "$PB" "$TOPUP" --rpc-url "$B"); echo "reserve top-up $TOPUP_TX (no other action from here)"
TOPUP_TS=$(cast block "$(cast receipt "$TOPUP_TX" blockNumber --rpc-url "$B")" -f timestamp --rpc-url "$B")

fi
END=$((SECONDS + 600)); ST=2; LAST=2
while [ $SECONDS -lt $END ]; do
  ST=$(state "$AID"); [ "$ST" != "$LAST" ] && echo "lasna t=$(now "$L") state=$ST"; LAST=$ST
  [ "$ST" -ge 5 ] && break
  pause 8
done
[ "$ST" = 5 ] || echo "WARNING: dividend not closed (state $ST)" >&2

FUNDED=$(baselogs "$PB" "$(cast keccak 'Funded(uint256,uint256,uint64,uint256)')" "$B0")
ACKS=$(baselogs "$CB" "$(cast keccak 'Ack(bytes32,uint256)')" "$B0")
NFUND=$(echo "$FUNDED" | grep -c . || true)
echo "Funded logs on Base payout since declare: $NFUND"; echo "$FUNDED"
echo "Ack logs on Base control since declare:"; echo "$ACKS"
EXEC2=$(cast call "$CB" "executed(bytes32)(bool)" "$CMD" --rpc-url "$B")
EARM=$(call "$PB" "earmarked()(uint256)")
ENT_A=$(call "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$ALICE"); ENT_C=$(call "$PB" "entitlement(uint256,address)(uint256)" "$AID" "$CAROL")
KC=$(call "$KB" "balanceOf(address)(uint256)" "$CAROL")

j2() { python -c "
import sys,json
L=json.load(sys.stdin)
print(json.dumps([dict(tx=l['transactionHash'],block=int(l['blockNumber'],16),topics=l['topics'][1:],data=l['data']) for l in (L if isinstance(L,list) else [])]))"; }
WTRACK=$(lasnalogs "$WD" "Tracked(bytes32,uint8,uint256,uint256)" | j2)
WRESEND=$(lasnalogs "$WD" "Resend(bytes32,uint8,uint64)" | j2)
WCONF=$(lasnalogs "$WD" "Confirmed(bytes32,uint8)" | j2)
WSTUCK=$(lasnalogs "$WD" "Stuck(bytes32)" | j2)
RRESENT=$(lasnalogs "$REG" "Resent(bytes32,uint8,uint256,uint64)" | j2)
STATES=$(lasnalogs "$REG" "DividendState(uint256,uint8)" | j2)
FUNDREQ=$(lasnalogs "$REG" "FundRequested(uint256,bytes32,uint256)" | j2)
echo "watchdog Resend: $WRESEND"; echo "register Resent: $RRESENT"; echo "watchdog Confirmed: $WCONF"; echo "watchdog Stuck: $WSTUCK"
echo "Base control executed=$EXEC2 earmarked=$EARM ent alice=$ENT_A carol=$ENT_C carol received=$KC"

FJSON=$(echo "$FUNDED" | python -c "import sys,json;print(json.dumps([dict(tx=a,block=int(b)) for a,b in (l.split() for l in sys.stdin if l.strip())]))")
AJSON=$(echo "$ACKS" | python -c "import sys,json;print(json.dumps([dict(tx=a,block=int(b)) for a,b in (l.split() for l in sys.stdin if l.strip())]))")
OUT=evidence/phase5-watchdog-$RT.json
cat > "$OUT" <<JSON
{"scenario":"phase5-watchdog-failed-fund-resent","actionId":$AID,"recordTime":$RT,"payTime":$PT,"fundCommandBase":"$CMD",
 "addresses":{"alice":"$ALICE","carol":"$CAROL","register":"$REG","watchdog":"$WD","baseControl":"$CB","basePayout":"$PB"},
 "txs":{"issue":"$ISSUE_TX","toCarol":"$CAROL_TX","declare":"$DECL_TX","reserveTopUp":"$TOPUP_TX"},
 "cutLasnaTime":$T_CUT,"afterCut30s":{"baseControlExecuted":$EXEC1,"state":$ST1},"topUpTime":$TOPUP_TS,
 "lasna":{"fundRequested":$FUNDREQ,"watchdogTracked":$WTRACK,"watchdogResend":$WRESEND,"registerResent":$RRESENT,
   "watchdogConfirmed":$WCONF,"watchdogStuck":$WSTUCK,"states":$STATES},
 "base":{"fundedLogs":$FJSON,"fundedCount":$NFUND,"ackLogs":$AJSON,"controlExecuted":$EXEC2,"earmarkedAfter":"$EARM",
   "entitlementAlice":"$ENT_A","entitlementCarol":"$ENT_C","carolReceived":"$KC"},
 "finalState":$ST}
JSON
echo "wrote $OUT"
