#!/usr/bin/env bash
# v12 deploy: v11 + KarryrEscrow (custodian), cross-chain mandates (KarryrMandateRelay on Unichain, KarryrMandateInbox
# on Base with a kUSD float, KarryrMandateAgent on Lasna). The agent address is precomputed from the Lasna nonce.
# v11 deploy (replay + resync recovery): identical to v10 with the recovery-capable Bridge, Stock and Register.
# Phase 10 (v10) contents: as v8, plus KarryrPool / KarryrOrders / KarryrAlerts / KarryrOptions on Unichain and
# KarryrOptions on Base; both Controls get the full split-target list and their pool for the ex-date.
# Phase 8 contents: KarryrMandates now takes the demo KarryrPool (reinvest).
# Phase 7 contents: adds the KARRYR Rights adapters on Base (KarryrVesting, KarryrClaimLink, KarryrVault) and registers
# each as a custodian on the Register (addCustodian subscribes to its Custody events).
# Phase 6 contents: adds split wiring (KarryrLending.setControl, Control.setSplitTargets on both chains) and on Base
# the demo KarryrPool, KarryrOrders, KarryrAlerts and the NaiveLending CONTROL market. Pool liquidity is seeded by the
# scenario (after the Register exists, so it sees the issuance).
# Phase 5 contents: adds KarryrWatchdog on Lasna (funded) and Register.setWatchdog. RESERVE_BASE sets the Base
# Payout reserve (0 = start empty, used by the watchdog gate to make the first fund callback fail for real).
# Phase 4 contents (adds KarryrUsdRouter + KarryrMandates on Base, router pre-funded from the Aave testnet faucet): Control/Stock/Bridge/kUSD/Payout/Lending on Base + Unichain, Issuer on Base (callback sender = precomputed
# Register), then Register on Lasna. Seeds each Payout with a kUSD reserve. Writes evidence/deploy-phase12.json. Reads keys/RPCs from .env only.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . <(tr -d '\r' < ../.env); set +a
K=$DEPLOYER_PRIVATE_KEY; A=$DEPLOYER_ADDRESS
BASE=84532; UNI=1301
PROXY_BASE=0x476F44b11F5C942c58f4c8E3d0300E5710743585
PROXY_UNI=0x775c9B990ADe401060B78D0e98684eEf8d2466C1
SYSTEM=0x8888888888888888888888888888888888888888
AAVE_POOL=0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27
AAVE_USDC=0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f
AAVE_FAUCET=0xD9145b5F45Ad4519c7ACcD6E0A4A82e83bB8A6Dc
ROUTER_FLOAT=${ROUTER_FLOAT:-10000000000} # 10,000 test USDC
DELAY=${DELAY:-30}
RESERVE=${RESERVE:-1000000000000} # 1,000,000 kUSD (6 dp) per chain
RESERVE_BASE=${RESERVE_BASE:-$RESERVE}

create() { # rpc contract args... → prints "address txhash"
  local rpc=$1 c=$2; shift 2
  local out n
  for n in 1 2 3 4; do
    out=$(forge create "$c" --rpc-url "$rpc" --private-key "$K" --broadcast --json "$@" 2>&1) && break
    echo "$out" | grep -qiE "nonce too low|HTTP request failed|error sending request|timed out|connection|stream error|502|503|429" || break; sleep 6
  done
  local addr tx
  addr=$(echo "$out" | grep -o '"deployedTo": *"0x[0-9a-fA-F]\{40\}"' | grep -o '0x[0-9a-fA-F]\{40\}' | head -1)
  tx=$(echo "$out" | grep -o '"transactionHash": *"0x[0-9a-fA-F]\{64\}"' | grep -o '0x[0-9a-fA-F]\{64\}' | head -1)
  [ -n "$addr" ] && [ -n "$tx" ] || { echo "create failed for $c: $out" >&2; exit 1; }
  echo "$addr $tx"
}
send() {
  local out n
  for n in 1 2 3 4; do
    out=$(cast send "$@" --private-key "$K" 2>&1) && break
    echo "$out" | grep -qiE "nonce too low|HTTP request failed|error sending request|timed out|connection|stream error|502|503|429" || break; sleep 6
  done
  echo "$out" | grep -q '^status *1' || { echo "send failed: $out" >&2; exit 1; }
  echo "$out" | awk '/^transactionHash/{print $2}'
}

LN=$(cast nonce "$A" --rpc-url "$LASNA_RPC")
REG=$(cast compute-address "$A" --nonce "$LN" | awk '{print $NF}')
echo "Register will be at $REG (Lasna nonce $LN)"

side() { # rpc proxy peer fund reserve
  local rpc=$1 proxy=$2 peer=$3 fund=$4 reserve=$5
  _o=$(create "$rpc" src/shared/KarryrControl.sol:KarryrControl --value "$fund" --constructor-args "$proxy" "$REG") || exit 1; read -r CTRL CTX <<< "$_o"
  _o=$(create "$rpc" src/shared/KarryrStock.sol:KarryrStock --constructor-args "${ASSET_NAME:-KARRYR Apple}" "${ASSET_SYMBOL:-kAAPL}" "$CTRL") || exit 1; read -r STK STX <<< "$_o"
  _o=$(create "$rpc" src/shared/KarryrBridge.sol:KarryrBridge --constructor-args "$STK" "$CTRL" "$peer") || exit 1; read -r BRG BTX <<< "$_o"
  _o=$(create "$rpc" src/shared/KUSD.sol:KUSD) || exit 1; read -r CASH KTX <<< "$_o"
  _o=$(create "$rpc" src/shared/KarryrPayout.sol:KarryrPayout --constructor-args "$CASH" "$CTRL" "$STK" "$BRG") || exit 1; read -r PAY PTX <<< "$_o"
  _o=$(create "$rpc" src/shared/KarryrLending.sol:KarryrLending --constructor-args "$STK" "$CASH" 100000000) || exit 1; read -r LND LTX <<< "$_o"
  T1=$(send "$STK" "setBridge(address)" "$BRG" --rpc-url "$rpc")
  T2=$(send "$CTRL" "setTargets(address,address)" "$BRG" "$PAY" --rpc-url "$rpc")
  T3=none; [ "$reserve" != 0 ] && T3=$(send "$CASH" "mint(address,uint256)" "$PAY" "$reserve" --rpc-url "$rpc")
  T4=$(send "$CASH" "mint(address,uint256)" "$LND" "$RESERVE" --rpc-url "$rpc")
  T5=$(send "$LND" "setControl(address)" "$CTRL" --rpc-url "$rpc")
  echo "{\"control\":\"$CTRL\",\"stock\":\"$STK\",\"bridge\":\"$BRG\",\"kusd\":\"$CASH\",\"payout\":\"$PAY\",\"lending\":\"$LND\",\"txs\":{\"control\":\"$CTX\",\"stock\":\"$STX\",\"bridge\":\"$BTX\",\"kusd\":\"$KTX\",\"payout\":\"$PTX\",\"setBridge\":\"$T1\",\"setTargets\":\"$T2\",\"reserveMint\":\"$T3\",\"lending\":\"$LTX\",\"lendingLiquidity\":\"$T4\",\"lendingSetControl\":\"$T5\"}}"
}

# RESUME_BASE=<json> reuses an already-deployed Base side (resume after a Unichain RPC failure).
if [ -n "${RESUME_BASE:-}" ]; then SB=$RESUME_BASE; else SB=$(side "$BASE_SEPOLIA_RPC" $PROXY_BASE $UNI 0.001ether "$RESERVE_BASE") || exit 1; fi; echo "base: $SB"
SU=$(side "$UNICHAIN_SEPOLIA_RPC" $PROXY_UNI $BASE 0.0003ether "$RESERVE") || exit 1; echo "uni: $SU"
_o=$(create "$BASE_SEPOLIA_RPC" src/base/KarryrIssuer.sol:KarryrIssuer) || exit 1; read -r ISS ITX <<< "$_o"; echo "issuer: $ISS"
g() { echo "$1" | python -c "import sys,json;print(json.load(sys.stdin)['$2'])"; }
BK=$(g "$SB" kusd); BP=$(g "$SB" payout); BS=$(g "$SB" stock); BC=$(g "$SB" control); BL=$(g "$SB" lending)
US=$(g "$SU" stock); UC=$(g "$SU" control); UL=$(g "$SU" lending)
B=$BASE_SEPOLIA_RPC
_o=$(create "$B" src/base/KarryrPool.sol:KarryrPool --constructor-args "$BS" "$BK") || exit 1; read -r POOL POOLTX <<< "$_o"
_o=$(create "$B" src/base/KarryrOrders.sol:KarryrOrders --constructor-args "$BS" "$BK") || exit 1; read -r ORD ORDTX <<< "$_o"
_o=$(create "$B" src/base/KarryrAlerts.sol:KarryrAlerts --constructor-args "$POOL") || exit 1; read -r ALR ALRTX <<< "$_o"
_o=$(create "$B" src/base/NaiveLending.sol:NaiveLending --constructor-args "$BS" "$BK" "$POOL") || exit 1; read -r NAIVE NAIVETX <<< "$_o"
S1=$(send "$POOL" "setControl(address)" "$BC" --rpc-url "$B")
S2=$(send "$ORD" "setControl(address)" "$BC" --rpc-url "$B")
S3=$(send "$ALR" "setControl(address)" "$BC" --rpc-url "$B")
UK=$(g "$SU" kusd); U=$UNICHAIN_SEPOLIA_RPC
_o=$(create "$B" src/shared/KarryrOptions.sol:KarryrOptions --constructor-args "$BS" "$BK") || exit 1; read -r OPTB OPTBTX <<< "$_o"
_o=$(create "$U" src/base/KarryrPool.sol:KarryrPool --constructor-args "$US" "$UK") || exit 1; read -r POOLU POOLUTX <<< "$_o"
_o=$(create "$U" src/base/KarryrOrders.sol:KarryrOrders --constructor-args "$US" "$UK") || exit 1; read -r ORDU ORDUTX <<< "$_o"
_o=$(create "$U" src/base/KarryrAlerts.sol:KarryrAlerts --constructor-args "$POOLU") || exit 1; read -r ALRU ALRUTX <<< "$_o"
_o=$(create "$U" src/shared/KarryrOptions.sol:KarryrOptions --constructor-args "$US" "$UK") || exit 1; read -r OPTU OPTUTX <<< "$_o"
S7=$(send "$OPTB" "setControl(address)" "$BC" --rpc-url "$B")
S8=$(send "$POOLU" "setControl(address)" "$UC" --rpc-url "$U")
S9=$(send "$ORDU" "setControl(address)" "$UC" --rpc-url "$U")
S10=$(send "$ALRU" "setControl(address)" "$UC" --rpc-url "$U")
S11=$(send "$OPTU" "setControl(address)" "$UC" --rpc-url "$U")
S4=$(send "$BC" "setSplitTargets(address,address[],address)" "$BS" "[$BL,$POOL,$ORD,$ALR,$OPTB]" "$POOL" --rpc-url "$B")
S5=$(send "$UC" "setSplitTargets(address,address[],address)" "$US" "[$UL,$POOLU,$ORDU,$ALRU,$OPTU]" "$POOLU" --rpc-url "$U")
echo "options base $OPTB; unichain pool $POOLU orders $ORDU alerts $ALRU options $OPTU"
S6=$(send "$BK" "mint(address,uint256)" "$NAIVE" "$RESERVE" --rpc-url "$B")
echo "pool: $POOL orders: $ORD alerts: $ALR naive(control): $NAIVE"
_o=$(create "$B" src/base/KarryrVesting.sol:KarryrVesting --constructor-args "$BS") || exit 1; read -r VEST VESTTX <<< "$_o"
_o=$(create "$B" src/base/KarryrClaimLink.sol:KarryrClaimLink --constructor-args "$BS" "$BK" "$BP") || exit 1; read -r LINK LINKTX <<< "$_o"
_o=$(create "$B" src/base/KarryrVault.sol:KarryrVault --constructor-args "$BS") || exit 1; read -r VAULT VAULTTX <<< "$_o"
echo "vesting: $VEST claimLink: $LINK vault: $VAULT"
_o=$(create "$BASE_SEPOLIA_RPC" src/base/KarryrUsdRouter.sol:KarryrUsdRouter --constructor-args "$BK" $AAVE_USDC) || exit 1; read -r RTR RTRTX <<< "$_o"
_o=$(create "$BASE_SEPOLIA_RPC" src/base/KarryrMandates.sol:KarryrMandates --constructor-args "$BK" $AAVE_USDC $AAVE_POOL "$RTR" "$POOL") || exit 1; read -r MND MNDTX <<< "$_o"
M1=$(send "$MND" "setPayout(address)" "$BP" --rpc-url "$BASE_SEPOLIA_RPC")
M2=$(send "$BP" "setMandates(address)" "$MND" --rpc-url "$BASE_SEPOLIA_RPC")
M3=$(send $AAVE_FAUCET "mint(address,address,uint256)" $AAVE_USDC "$RTR" "$ROUTER_FLOAT" --rpc-url "$BASE_SEPOLIA_RPC")
echo "router: $RTR mandates: $MND"

[ "$(cast nonce "$A" --rpc-url "$LASNA_RPC")" = "$LN" ] || { echo "Lasna nonce moved; abort"; exit 1; }
# Lasna public RPC rejects gasLimit*maxFee > 1 lREACT: use legacy gas price explicitly.
_o=$(create "$LASNA_RPC" src/reactive/KarryrRegister.sol:KarryrRegister --legacy --gas-price 110gwei --gas-limit 8000000 \
  --constructor-args $BASE "($(g "$SB" stock),$(g "$SB" bridge),$(g "$SB" control),$(g "$SB" payout),$(g "$SB" lending))" $UNI "($(g "$SU" stock),$(g "$SU" bridge),$(g "$SU" control),$(g "$SU" payout),$(g "$SU" lending))" "$ISS" "$DELAY") || exit 1; read -r RADDR RTX <<< "$_o"
[ "${RADDR,,}" = "${REG,,}" ] || { echo "Register at $RADDR, expected $REG"; exit 1; }
DTX=$(send $SYSTEM "depositTo(address)" "$RADDR" --value ${REG_DEPOSIT:-4}ether --legacy --gas-price 110gwei --gas-limit 200000 --rpc-url "$LASNA_RPC")
_o=$(create "$LASNA_RPC" src/reactive/KarryrWatchdog.sol:KarryrWatchdog --legacy --gas-price 110gwei --gas-limit 3000000 \
  --constructor-args "$RADDR" $BASE "$(g "$SB" control)" $UNI "$(g "$SU" control)") || exit 1; read -r WD WDTX <<< "$_o"
WSET=$(send "$RADDR" "setWatchdog(address)" "$WD" --legacy --gas-price 110gwei --gas-limit 200000 --rpc-url "$LASNA_RPC")
WDEP=$(send $SYSTEM "depositTo(address)" "$WD" --value ${WD_DEPOSIT:-1}ether --legacy --gas-price 110gwei --gas-limit 200000 --rpc-url "$LASNA_RPC")
echo "watchdog: $WD"
AC1=$(send "$RADDR" "addCustodian(uint256,address)" $BASE "$VEST" --legacy --gas-price 110gwei --gas-limit 300000 --rpc-url "$LASNA_RPC")
AC2=$(send "$RADDR" "addCustodian(uint256,address)" $BASE "$LINK" --legacy --gas-price 110gwei --gas-limit 300000 --rpc-url "$LASNA_RPC")
AC3=$(send "$RADDR" "addCustodian(uint256,address)" $BASE "$VAULT" --legacy --gas-price 110gwei --gas-limit 300000 --rpc-url "$LASNA_RPC")
_o=$(create "$B" src/base/KarryrEscrow.sol:KarryrEscrow --constructor-args "$BS") || exit 1; read -r ESC ESCTX <<< "$_o"
AC4=$(send "$RADDR" "addCustodian(uint256,address)" $BASE "$ESC" --legacy --gas-price 110gwei --gas-limit 300000 --rpc-url "$LASNA_RPC")
echo "escrow: $ESC"
# cross-chain mandates: relay (Unichain) + inbox (Base) accept only the agent, deployed next on Lasna
AN=$(cast nonce "$A" --rpc-url "$LASNA_RPC"); AGENT=$(cast compute-address "$A" --nonce "$AN" | awk '{print $NF}')
UPAY=$(g "$SU" payout); UK2=$(g "$SU" kusd)
_o=$(create "$UNICHAIN_SEPOLIA_RPC" src/shared/KarryrMandateRelay.sol:KarryrMandateRelay --value 0.0003ether --constructor-args $PROXY_UNI "$AGENT" "$UK2" "$UPAY" $BASE) || exit 1; read -r RELAY RELAYTX <<< "$_o"
_o=$(create "$B" src/base/KarryrMandateInbox.sol:KarryrMandateInbox --value 0.001ether --constructor-args $PROXY_BASE "$AGENT" "$BK" "$MND") || exit 1; read -r INBOX INBOXTX <<< "$_o"
[ "$(cast nonce "$A" --rpc-url "$LASNA_RPC")" = "$AN" ] || { echo "Lasna nonce moved; abort"; exit 1; }
_o=$(create "$LASNA_RPC" src/reactive/KarryrMandateAgent.sol:KarryrMandateAgent --legacy --gas-price 110gwei --gas-limit 3000000 --constructor-args $UNI "$RELAY" $BASE "$INBOX") || exit 1; read -r AADDR AGTX <<< "$_o"
[ "${AADDR,,}" = "${AGENT,,}" ] || { echo "agent at $AADDR, expected $AGENT"; exit 1; }
AGDEP=$(send $SYSTEM "depositTo(address)" "$AGENT" --value ${AGENT_DEPOSIT:-0.5}ether --legacy --gas-price 110gwei --gas-limit 200000 --rpc-url "$LASNA_RPC")
X1=$(send "$UPAY" "setRelay(address)" "$RELAY" --rpc-url "$UNICHAIN_SEPOLIA_RPC")
X2=$(send "$MND" "setIncomeSource(address,bool)" "$INBOX" true --rpc-url "$B")
X3=$(send "$BK" "mint(address,uint256)" "$INBOX" 10000000000 --rpc-url "$B")
echo "relay $RELAY inbox $INBOX agent $AGENT"

mkdir -p ../evidence
cat > ../evidence/${OUT_JSON:-deploy-phase12.json} <<JSON
{"symbol":"${ASSET_SYMBOL:-kAAPL}","deployer":"$A","delaySeconds":$DELAY,
 "lasna":{"register":"$RADDR","deployTx":"$RTX","depositTx":"$DTX","watchdog":"$WD","watchdogDeployTx":"$WDTX","setWatchdogTx":"$WSET","watchdogDepositTx":"$WDEP"},
 "reserveBase":"$RESERVE_BASE",
 "crossChain":{"relay":"$RELAY","relayDeployTx":"$RELAYTX","inbox":"$INBOX","inboxDeployTx":"$INBOXTX","agent":"$AGENT","agentDeployTx":"$AGTX","agentDepositTx":"$AGDEP",
   "payoutSetRelayTx":"$X1","mandatesSetIncomeSourceTx":"$X2","inboxFloatMintTx":"$X3"},
 "escrow":{"address":"$ESC","deployTx":"$ESCTX","addCustodianTx":"$AC4"},
 "rights":{"vesting":"$VEST","vestingDeployTx":"$VESTTX","claimLink":"$LINK","claimLinkDeployTx":"$LINKTX","vault":"$VAULT","vaultDeployTx":"$VAULTTX",
   "addCustodianVestingTx":"$AC1","addCustodianClaimLinkTx":"$AC2","addCustodianVaultTx":"$AC3"},
 "sync":{"pool":"$POOL","poolDeployTx":"$POOLTX","orders":"$ORD","ordersDeployTx":"$ORDTX","alerts":"$ALR","alertsDeployTx":"$ALRTX",
   "naiveLendingControlMarket":"$NAIVE","naiveDeployTx":"$NAIVETX","poolSetControl":"$S1","ordersSetControl":"$S2","alertsSetControl":"$S3",
   "baseSetSplitTargets":"$S4","uniSetSplitTargets":"$S5","naiveLiquidity":"$S6",
   "optionsBase":"$OPTB","optionsBaseDeployTx":"$OPTBTX","poolUni":"$POOLU","poolUniDeployTx":"$POOLUTX","ordersUni":"$ORDU","ordersUniDeployTx":"$ORDUTX",
   "alertsUni":"$ALRU","alertsUniDeployTx":"$ALRUTX","optionsUni":"$OPTU","optionsUniDeployTx":"$OPTUTX",
   "setControlTxs":["$S7","$S8","$S9","$S10","$S11"]},
 "issuer":{"address":"$ISS","deployTx":"$ITX"},
 "mandates":{"address":"$MND","deployTx":"$MNDTX","setPayoutTx":"$M1","payoutSetMandatesTx":"$M2",
   "router":"$RTR","routerDeployTx":"$RTRTX","routerFloatMintTx":"$M3","aavePool":"$AAVE_POOL","aaveUsdc":"$AAVE_USDC","aaveFaucet":"$AAVE_FAUCET"},
 "baseSepolia":$SB,
 "unichainSepolia":$SU}
JSON
echo "written evidence/${OUT_JSON:-deploy-phase12.json}"
