#!/usr/bin/env bash
# Resume a v12 deploy that stopped after the Register (Lasna DNS failure while creating the Watchdog). Every Base and
# Unichain contract and the Register were already deployed and wired; their addresses are read back from chain (the
# Register's cfg, the Payouts' cash) or taken from the original run's output (contracts the Register does not reference).
# Continues: Watchdog, setWatchdog, deposits, custodians, escrow, cross-chain mandates. Writes evidence/deploy-phase12.json.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . <(tr -d '\r' < ../.env); set +a
K=$DEPLOYER_PRIVATE_KEY; A=$DEPLOYER_ADDRESS; B=$BASE_SEPOLIA_RPC; U=$UNICHAIN_SEPOLIA_RPC; L=$LASNA_RPC
BASE=84532; UNI=1301; SYSTEM=0x8888888888888888888888888888888888888888
PROXY_BASE=0x476F44b11F5C942c58f4c8E3d0300E5710743585; PROXY_UNI=0x775c9B990ADe401060B78D0e98684eEf8d2466C1
RADDR=0x3ec7cdcBAe8ea67e0224543CeD65bDFcFcFb7C09
ISS=0x04D693F5d19D023cFde2700EDD36186e156890E2
MND=0x23D42AF174c6d2C1bdb97c79bDE3dB3ed9ff1748; RTR=0x4625632C727C4e4bdCF3C5C92D8b4626D3e9Cb11
POOL=0xbb5Ba6B82d1FE5311B66DB0A9dCa7587b3a3713e; ORD=0x1DC4E24608E8656D9B5524F1f50FABE585B3b56D; ALR=0xC656e335C5df43315CA9Ce0123c90739EB780205
NAIVE=0xD8B0B0e75EbbDc68828882a3bEdBcB371298eafF; OPTB=0x61c7cB48e74Fcd5992d9FDf7c619Acb2EFD77f52
POOLU=0x5f7AcC1Cb9ba61A535D63D32AfC4Ad0d6A79eee5; ORDU=0xC8589E964419dd54E77770032BdDEBE4164DA1EE; ALRU=0xA5DFA2dd90ae30f111b4947ef0aEe676cA129942; OPTU=0x4B0AdcC156C81B2e203A995053a9971700FC3Cb3
VEST=0x6D0bbad10235624e9450556142E0E7408e6B71D8; LINK=0x6211FE5193F2543A4bA7dDA621ED3a3c54a00d65; VAULT=0xc6d2908Ef8Eb76689884c3E635484B7ffe92f165

create() {
  local rpc=$1 c=$2; shift 2; local out n addr tx
  for n in 1 2 3 4 5; do
    out=$(forge create "$c" --rpc-url "$rpc" --private-key "$K" --broadcast --json "$@" 2>&1) && break
    echo "$out" | grep -qiE "nonce too low|HTTP request failed|error sending request|dns error|timed out|connection|stream error" || break; sleep 8
  done
  addr=$(echo "$out" | grep -o '"deployedTo": *"0x[0-9a-fA-F]\{40\}"' | grep -o '0x[0-9a-fA-F]\{40\}' | head -1)
  tx=$(echo "$out" | grep -o '"transactionHash": *"0x[0-9a-fA-F]\{64\}"' | grep -o '0x[0-9a-fA-F]\{64\}' | head -1)
  [ -n "$addr" ] && [ -n "$tx" ] || { echo "create failed for $c: $out" >&2; exit 1; }
  echo "$addr $tx"
}
send() {
  local out n
  for n in 1 2 3 4 5; do
    out=$(cast send "$@" --private-key "$K" 2>&1) && break
    echo "$out" | grep -qiE "nonce too low|HTTP request failed|error sending request|dns error|timed out|connection|stream error" || break; sleep 8
  done
  echo "$out" | grep -q '^status *1' || { echo "send failed: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}
cfg() { cast call "$RADDR" "cfg(uint256)(address,address,address,address,address)" "$1" --rpc-url "$L" | sed -n "$2p"; }
BS=$(cfg $BASE 1); BB=$(cfg $BASE 2); BC=$(cfg $BASE 3); BP=$(cfg $BASE 4); BL=$(cfg $BASE 5)
US=$(cfg $UNI 1); UB=$(cfg $UNI 2); UC=$(cfg $UNI 3); UP=$(cfg $UNI 4); UL=$(cfg $UNI 5)
BK=$(cast call "$BP" "cash()(address)" --rpc-url "$B"); UK=$(cast call "$UP" "cash()(address)" --rpc-url "$U")
echo "register $RADDR base stock $BS uni stock $US"

_o=$(create "$L" src/reactive/KarryrWatchdog.sol:KarryrWatchdog --legacy --gas-price 110gwei --gas-limit 3000000 --constructor-args "$RADDR" $BASE "$BC" $UNI "$UC"); read -r WD WDTX <<< "$_o"
WSET=$(send "$RADDR" "setWatchdog(address)" "$WD" --legacy --gas-price 110gwei --gas-limit 200000 --rpc-url "$L")
WDEP=$(send $SYSTEM "depositTo(address)" "$WD" --value ${WD_DEPOSIT:-0.6}ether --legacy --gas-price 110gwei --gas-limit 200000 --rpc-url "$L")
echo "watchdog $WD"
AC1=$(send "$RADDR" "addCustodian(uint256,address)" $BASE "$VEST" --legacy --gas-price 110gwei --gas-limit 300000 --rpc-url "$L")
AC2=$(send "$RADDR" "addCustodian(uint256,address)" $BASE "$LINK" --legacy --gas-price 110gwei --gas-limit 300000 --rpc-url "$L")
AC3=$(send "$RADDR" "addCustodian(uint256,address)" $BASE "$VAULT" --legacy --gas-price 110gwei --gas-limit 300000 --rpc-url "$L")
_o=$(create "$B" src/base/KarryrEscrow.sol:KarryrEscrow --constructor-args "$BS"); read -r ESC ESCTX <<< "$_o"
AC4=$(send "$RADDR" "addCustodian(uint256,address)" $BASE "$ESC" --legacy --gas-price 110gwei --gas-limit 300000 --rpc-url "$L")
echo "escrow $ESC"
AN=$(cast nonce "$A" --rpc-url "$L"); AGENT=$(cast compute-address "$A" --nonce "$AN" | awk '{print $NF}')
_o=$(create "$U" src/shared/KarryrMandateRelay.sol:KarryrMandateRelay --value 0.0003ether --constructor-args $PROXY_UNI "$AGENT" "$UK" "$UP" $BASE); read -r RELAY RELAYTX <<< "$_o"
_o=$(create "$B" src/base/KarryrMandateInbox.sol:KarryrMandateInbox --value 0.001ether --constructor-args $PROXY_BASE "$AGENT" "$BK" "$MND"); read -r INBOX INBOXTX <<< "$_o"
[ "$(cast nonce "$A" --rpc-url "$L")" = "$AN" ] || { echo "Lasna nonce moved; abort"; exit 1; }
_o=$(create "$L" src/reactive/KarryrMandateAgent.sol:KarryrMandateAgent --legacy --gas-price 110gwei --gas-limit 3000000 --constructor-args $UNI "$RELAY" $BASE "$INBOX"); read -r AADDR AGTX <<< "$_o"
[ "${AADDR,,}" = "${AGENT,,}" ] || { echo "agent at $AADDR, expected $AGENT"; exit 1; }
AGDEP=$(send $SYSTEM "depositTo(address)" "$AGENT" --value ${AGENT_DEPOSIT:-0.6}ether --legacy --gas-price 110gwei --gas-limit 200000 --rpc-url "$L")
X1=$(send "$UP" "setRelay(address)" "$RELAY" --rpc-url "$U")
X2=$(send "$MND" "setIncomeSource(address,bool)" "$INBOX" true --rpc-url "$B")
X3=$(send "$BK" "mint(address,uint256)" "$INBOX" 10000000000 --rpc-url "$B")
echo "relay $RELAY inbox $INBOX agent $AGENT"
side() { echo "{\"control\":\"$1\",\"stock\":\"$2\",\"bridge\":\"$3\",\"kusd\":\"$4\",\"payout\":\"$5\",\"lending\":\"$6\",\"txs\":{\"note\":\"deployed by deploy-phase12.sh before it stopped; addresses read back from the Register's cfg\"}}"; }
mkdir -p ../evidence
cat > ../evidence/deploy-phase12.json <<JSON
{"deployer":"$A","delaySeconds":30,"note":"v12 deploy resumed after a Lasna DNS failure (deploy-phase12-resume.sh); contracts created before the failure have no deploy tx recorded here",
 "lasna":{"register":"$RADDR","watchdog":"$WD","watchdogDeployTx":"$WDTX","setWatchdogTx":"$WSET","watchdogDepositTx":"$WDEP"},
 "issuer":{"address":"$ISS"},
 "crossChain":{"relay":"$RELAY","relayDeployTx":"$RELAYTX","inbox":"$INBOX","inboxDeployTx":"$INBOXTX","agent":"$AGENT","agentDeployTx":"$AGTX","agentDepositTx":"$AGDEP",
   "payoutSetRelayTx":"$X1","mandatesSetIncomeSourceTx":"$X2","inboxFloatMintTx":"$X3"},
 "escrow":{"address":"$ESC","deployTx":"$ESCTX","addCustodianTx":"$AC4"},
 "rights":{"vesting":"$VEST","claimLink":"$LINK","vault":"$VAULT","addCustodianVestingTx":"$AC1","addCustodianClaimLinkTx":"$AC2","addCustodianVaultTx":"$AC3"},
 "sync":{"pool":"$POOL","orders":"$ORD","alerts":"$ALR","naiveLendingControlMarket":"$NAIVE","optionsBase":"$OPTB","poolUni":"$POOLU","ordersUni":"$ORDU","alertsUni":"$ALRU","optionsUni":"$OPTU"},
 "mandates":{"address":"$MND","router":"$RTR"},
 "baseSepolia":$(side "$BC" "$BS" "$BB" "$BK" "$BP" "$BL"),
 "unichainSepolia":$(side "$UC" "$US" "$UB" "$UK" "$UP" "$UL")}
JSON
echo "written evidence/deploy-phase12.json"
