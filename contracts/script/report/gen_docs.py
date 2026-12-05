"""Generates docs/CLAIMS.md and docs/JUDGE.md from the real run files in evidence/ and the test sources.

Every claim cites test functions (checked to exist in contracts/test) and live transactions (read from the run file
by JSON path; the script fails if a path is missing). Transaction chains come from web/src/data/tx-chains.json
(resolved on-chain by web/scripts/resolve-chains.mjs). Usage: python contracts/script/report/gen_docs.py
"""
import glob, json, os, re, sys


def pct(xs, p):
    xs = sorted(xs)
    k = (len(xs) - 1) * p / 100
    f = int(k)
    return xs[f] if f == len(xs) - 1 else xs[f] + (xs[f + 1] - xs[f]) * (k - f)

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
EV = os.path.join(ROOT, "evidence")
TESTS = os.path.join(ROOT, "contracts", "test")
CHAINS = json.load(open(os.path.join(ROOT, "web", "src", "data", "tx-chains.json"), encoding="utf-8"))
EXPL = {84532: "https://sepolia.basescan.org", 1301: "https://sepolia.uniscan.xyz", 5318007: "https://lasna.reactscan.net"}
NAME = {84532: "Base Sepolia", 1301: "Unichain Sepolia", 5318007: "Lasna"}

test_src = {os.path.basename(f): open(f, encoding="utf-8").read() for f in glob.glob(os.path.join(TESTS, "*.t.sol"))}
errors = []


def run(prefix):
    fs = sorted(f for f in os.listdir(EV) if f.startswith(prefix) and f.endswith(".json"))
    if not fs:
        errors.append(f"no run file {prefix}*")
        return None, {}
    return fs[-1], json.load(open(os.path.join(EV, fs[-1]), encoding="utf-8"))


def get(d, path):
    cur = d
    for part in re.findall(r"[^.\[\]]+|\[\d+\]", path):
        cur = cur[int(part[1:-1])] if part.startswith("[") else cur[part]
    return cur


def tx(file, data, path):
    try:
        h = get(data, path)
    except (KeyError, IndexError, TypeError):
        errors.append(f"{file}: missing {path}")
        return f"`{path}` (missing)"
    c = CHAINS.get(str(h).lower())
    return f"[{h[:10]}…{h[-6:]}]({EXPL[c]}/tx/{h}) ({NAME[c]})" if c else f"`{h}` (chain not resolved)"


def test(ref):
    f, fn = ref.split(":")
    if f not in test_src or f"function {fn}(" not in test_src[f]:
        errors.append(f"test not found {ref}")
        return f"`{ref}` (NOT FOUND)"
    return f"`{f}` › `{fn}`"


R = {k: run(p) for k, p in {
    "bridge": "phase1-bridge-", "div": "phase2-dividend-1", "coll": "phase3-collateral-", "mand": "phase4-mandate-",
    "wd": "phase5-watchdog-", "split": "phase6-split-", "rights": "phase7-rights-", "opt": "phase8-options-",
    "swap": "phase9-rateswap-", "net": "phase9-netting-", "lat": "latency-bridge-", "demo": "demo-five-", "starve": "starve-", "recov": "recovery-1", "recovdiv": "recovery-dividend-", "xc": "phase12-crosschain-", "guard": "guard-drill-"}.items()}


def T(key, path):
    f, d = R[key]
    return tx(f, d, path) if f else "(no run)"


CLAIMS = [
    ("KARRYR Guard: money leaving a watched contract with no payment behind it freezes dividend payouts on every chain (live: Base +1 s, Unichain +2 s after the exploit); normal payments never trigger it; only the issuer releases.",
     ["Phase15.t.sol:test_drainOnBase_freezesBothChains_moneyOnUnichainStays", "Phase15.t.sol:test_normalDividend_bothChains_noAlarm",
      "Phase15.t.sol:test_holderClaims_noAlarm", "Phase15.t.sol:test_overpayment_alarms", "Phase15.t.sol:test_onlyGuardFreezes_onlyOwnerReleases"],
     [("guard", "exploit.tx"), ("guard", "frozen.base.tx"), ("guard", "frozen.unichain.tx"), ("guard", "released.base"), ("guard", "released.unichain")]),
    ("The demo: one record date, five people, both chains — Alice mid-bridge paid (a naive snapshot pays $0), Bob paid as a depositor with his Aave debt repaid, Dami vested, Ezra's gift held then claimed, Chidi safe through a 10-for-1 split.",
     ["Phase2.t.sol:test_m2_inTransitAtCut_notYetMinted", "Phase3.t.sol:test_m8_collateralDepositorPaidLendingNot",
      "Phase4.t.sol:test_m9_mandate8020_exactAmounts_autoPaid", "Phase7.t.sol:test_allCustodyTypesInOneDividend",
      "Phase6.t.sol:test_split10for1_naiveLiquidates_karryrDoesNot"],
     [("demo", "txs.declareDividend"), ("demo", "txs.aliceBridge"), ("demo", "txs.payUni"), ("demo", "txs.payBase"),
      ("demo", "txs.ezraClaim"), ("demo", "txs.declareSplit"), ("demo", "txs.naiveLiquidation")]),
    ("Scheduled ticks run every ~2 minutes while waiting and every 10 seconds near the cut; ex-date repricing on both chains; every command carries an epoch and a sequence number.",
     ["Phase10.t.sol:test_cron_slowWhileWaiting_fastNearTheCut_offWhenIdle", "Phase10.t.sol:test_exDividend_bothChainsPoolsRepriced",
      "Phase10.t.sol:test_everyCommandCarriesEpochAndSeq"], []),
    ("Options on the stock are rescaled by a split; a rate lock's income follows the holder's mandate.",
     ["Phase10.t.sol:test_optionsRescaledOnSplit_bothChains", "Phase10.t.sol:test_rateLockIncome_routedThroughMandate"], []),
    ("Every step runs on-chain with no keeper: origin event → Reactive reaction → destination callback, each with a tx hash.",
     ["Phase1.t.sol:test_register_fullBridgeWithDelay"],
     [("bridge", "originBurnTx"), ("bridge", "reactiveMintRequestTx"), ("bridge", "callbackMintTx")]),
    ("KARRYR Proof: supply(Base) + supply(Unichain) + in transit = total issued, during and after a transfer in flight.",
     ["Phase1.t.sol:test_register_missingIssuedEventFailsInvariant"],
     [("bridge", "invariantEventTxs[0]")]),
    ("A holder whose transfer is in flight at the record time is paid once, on the destination chain.",
     ["Phase2.t.sol:test_m2_inTransitAtCut_notYetMinted", "Phase2.t.sol:test_m2_transferSpansRecordTime_paidOnceOnDestinationToRecipient", "Phase2.t.sol:test_m1_transferFinishedBeforeRecordTime_entitlementOnDestination",
      "Phase2.t.sol:test_m3_transferBurnedAfterRecordTime_entitlementStaysWithSenderOnSource"],
     [("div", "txs.bridgeBurn"), ("div", "bobMintTx"), ("div", "reactive.invariant[0].tx"), ("div", "txs.pushPayUni1")]),
    ("Duplicate and out-of-order event delivery leave identical accounting; a missing event keeps the settlement closed.",
     ["Phase2.t.sol:test_m4_duplicateLogsIdenticalState", "Phase2.t.sol:test_m5_outOfOrderAcrossChainsIdenticalAccounting",
      "Phase2.t.sol:test_m6_missingEventKeepsSettlementClosed"], []),
    ("Each chain's Payout re-verifies the snapshot before funding; a mismatch means no Ack and the dividend never opens.",
     ["Phase3.t.sol:test_payout_rejectsWrongCustodyAttribution", "Phase2.t.sol:test_payout_insufficientReserveNoAck"], []),
    ("Dividend balance: total = allocated + withheld + residual.",
     ["Phase2.t.sol:test_dividendBalance_roundingResidualAccounted"], [("div", "reactive.dividendBalance[0].tx")]),
    ("KARRYR Rights: shares posted as loan collateral pay the depositor; the lending contract gets nothing.",
     ["Phase3.t.sol:test_m8_collateralDepositorPaidLendingNot"], [("coll", "txs.deposit"), ("coll", "txs.pushPay")]),
    ("Mandates repay real Aave v3 debt at pay time with no user action.",
     ["Phase4.t.sol:test_m9_mandate8020_exactAmounts_autoPaid", "Phase4.t.sol:test_m11_twoConsecutiveCycles_mandateRunsBothTimes"],
     [("mand", "txs.setMandate"), ("mand", "payTx.hash")]),
    ("A dropped callback is re-sent by the Watchdog with stepped gas; funds are not doubled.",
     ["Phase5.t.sol:test_m7_failedFundCallback_resent_noDoubleFunding", "Phase5.t.sol:test_gasStepping_thenStuck_actionStaysClosed"],
     [("wd", "lasna.watchdogResend[0].tx"), ("wd", "lasna.watchdogResend[1].tx"), ("wd", "base.fundedLogs[0].tx")]),
    ("KARRYR Sync: a 10-for-1 split commits on every chain before any chain resumes; a naive market liquidates, KARRYR does not.",
     ["Phase6.t.sol:test_split10for1_naiveLiquidates_karryrDoesNot", "Phase6.t.sol:test_m10_commitPartiallyAcked_noChainResumes"],
     [("split", "declareTx"), ("split", "commandsAndAcks[2].ackTx"), ("split", "commandsAndAcks[3].ackTx"),
      ("split", "commandsAndAcks[4].ackTx"), ("split", "naiveLiquidationTx")]),
    ("Ex-dividend: the demo pool price drops by the dividend at the record date.",
     ["Phase6.t.sol:test_exDividend_poolPriceDropsByDividend"], [("opt", "exDividendLive.tx")]),
    ("Rights adapters: vesting pays the grantee, a claim link holds the dividend for whoever claims, a vault pays pro rata.",
     ["Phase7.t.sol:test_vesting_unvestedSharesPayTheGrantee", "Phase7.t.sol:test_claimLink_dividendHeldUntilClaimed",
      "Phase7.t.sol:test_vault_dividendProRataToShareholders"],
     [("rights", "txs.grant"), ("rights", "txs.gift"), ("rights", "txs.ezraClaim"), ("rights", "txs.fayVaultDeposit")]),
    ("KARRYR Claims: selling after the record date keeps the claim; the buyer has none.",
     ["Phase7.t.sol:test_claims_sellingAfterRecordDateKeepsClaim"], [("rights", "txs.hanaSellsAfterRecordDate")]),
    ("Mandate options: reinvest and savings execute in one cycle.",
     ["Phase4.t.sol:test_p8_reinvestAndSavings_oneCycle"], [("opt", "txs.setMandate"), ("opt", "txs.pay")]),
    ("P2 fixed-rate lock: Reactive computes the Aave index and settles each period; margin call and unwind work.",
     ["Phase9.t.sol:test_swap_threePeriods_toMaturity_positionTransferable", "Phase9.t.sol:test_marginCall_thenUnwind"],
     [("swap", "settled[0].tx"), ("swap", "settled[3].tx"), ("swap", "marginCallsAndClosures[1].tx")]),
    ("P2 netting: only the difference between the two directions moves.",
     ["Phase9Net.t.sol:test_net_onlyDifferenceMoves"], [("net", "netted[0].tx"), ("net", "baseSettled[0].tx"), ("net", "uniSettled[0].tx")]),
    ("Events Reactive drops while a reactive contract is out of funds are recovered by anyone, with no keeper: replay the missed burns/mints and resync supply; the next dividend is correct.",
     ["Phase11.t.sol:test_missedBurn_replayed_mintsAndLedgerRecovers", "Phase11.t.sol:test_supplySyncBeforeBurnReplay_noDoubleCount",
      "Phase11.t.sol:test_dividendAfterRecovery_opensAndPaysRight", "Phase11.t.sol:test_withoutRecovery_dividendNeverOpens"],
     [("starve", "bridgesWhileInDebt[0]"), ("starve", "debtPaidTx"), ("recov", "actions[0].replayTx"), ("recovdiv", "declareTx")]),
    ("Cross-chain mandates: a dividend on Unichain repays real Aave debt on Base — reserved, executed, consumed, paid exactly once (refunded to the wallet if the destination never executes).",
     ["Phase12.t.sol:test_crossChainMandate_unichainDividendRepaysAaveOnBase", "Phase12.t.sol:test_crossChainMandate_destinationNeverExecutes_voidThenRefundOnce"],
     [("xc", "crossChainMandate.reservedTx_unichain"), ("xc", "crossChainMandate.executedTx_base"), ("xc", "crossChainMandate.consumedTx_unichain")]),
    ("Escrow adapter, claims payout destination and settlement conservation (allocated = paid + outstanding).",
     ["Phase12.t.sol:test_escrow_incomeFollowsTheAgreement", "Phase12.t.sol:test_payTo_andSettlementConservation"],
     [("xc", "setupTxs.escrowCreate"), ("xc", "setupTxs.setPayTo")]),
    ("Reinvest respects a price limit; reverse splits work; a split reopens only when the price moved by the split ratio; the Watchdog raises a funding alarm.",
     ["Phase12.t.sol:test_reinvest_respectsPriceLimit", "Phase12.t.sol:test_reverseSplit_1for10",
      "Phase12.t.sol:test_resumeBlockedUntilPriceContinuityHolds", "Phase12.t.sol:test_watchdog_fundingAlarm_andOutageWindow"], []),
    ("Every react() path stays under the 700k budget.",
     ["Phase2.t.sol:test_gas_cutWithFullHolderSetUnderBudget", "Phase5.t.sol:test_gas_watchdogFundResendUnderBudget",
      "Phase6.t.sol:test_gas_splitReactPathsUnderBudget", "Phase9.t.sol:test_gas_agentTickEightSwapsUnderBudget",
      "Phase9Net.t.sol:test_gas_batchCloseUnderBudget"], []),
]


def claims_md():
    out = ["# CLAIMS — every claim mapped to its proof", "",
           "Generated by `contracts/script/report/gen_docs.py` from `evidence/` and `contracts/test/`. Tests: `cd contracts && forge test`.", ""]
    for i, (claim, tests, txs) in enumerate(CLAIMS, 1):
        out.append(f"## {i}. {claim}")
        out.append("- Tests: " + "; ".join(test(t) for t in tests))
        if txs:
            out.append("- Live: " + "; ".join(f"`{R[k][0]}` {p}: {T(k, p)}" for k, p in txs))
        out.append("")
    return "\n".join(out)


def judge_md():
    out = ["# JUDGE — evidence summary", "",
           "Generated by `contracts/script/report/gen_docs.py` from the run files in `evidence/`. Every hash links to its explorer; "
           "the chain of each hash was resolved on-chain.", ""]
    dep = json.load(open(os.path.join(EV, "deploy-phase12.json"), encoding="utf-8"))
    out += ["## Deployed contracts (current full deployment: deploy-phase12.json)", "", "| Contract | Chain | Address |", "|---|---|---|"]
    rows = [("KarryrRegister", 5318007, dep["lasna"]["register"]), ("KarryrWatchdog", 5318007, dep["lasna"]["watchdog"]),
            ("KarryrIssuer", 84532, dep["issuer"]["address"]), ("KarryrMandates", 84532, dep["mandates"]["address"])]
    for side, cid in (("baseSepolia", 84532), ("unichainSepolia", 1301)):
        for k in ("control", "stock", "bridge", "kusd", "payout", "lending"):
            rows.append((k, cid, dep[side][k]))
    for k, v in dep.get("rights", {}).items():
        if not k.endswith("Tx"):
            rows.append((k, 84532, v))
    for k in ("pool", "orders", "alerts", "naiveLendingControlMarket", "optionsBase"):
        rows.append((k, 84532, dep["sync"][k]))
    for k in ("poolUni", "ordersUni", "alertsUni", "optionsUni"):
        rows.append((k, 1301, dep["sync"][k]))
    for f, label, chain, path in (("deploy-phase9.json", "KarryrRateSwap", 84532, "rateSwap.address"),
                                  ("deploy-phase9.json", "KarryrRateAgent", 5318007, "rateAgent.address"),
                                  ("deploy-phase9-netting.json", "KarryrCashNet (Base)", 84532, "cashNetBase.address"),
                                  ("deploy-phase9-netting.json", "KarryrCashNet (Unichain)", 1301, "cashNetUni.address"),
                                  ("deploy-phase9-netting.json", "KarryrNetAgent", 5318007, "netAgent.address")):
        rows.append((label, chain, get(json.load(open(os.path.join(EV, f), encoding="utf-8")), path)))
    for n, c, a in rows:
        out.append(f"| {n} | {NAME[c]} | [{a}]({EXPL[c]}/address/{a}) |")
    out += ["", "Earlier deployments (one per phase) are listed in `docs/VERIFIED_ADDRESSES.md`.", ""]

    out += ["## Full loops: origin → reaction → callback", ""]
    loops = [
        ("THE DEMO: one record date, five people", "demo", [("origin: declare dividend (Base)", "txs.declareDividend"),
            ("Alice bridges before the record date (Base)", "txs.aliceBridge"), ("callback: pay on Base (Bob's Aave repay inside)", "txs.payBase"),
            ("callback: pay on Unichain (Alice)", "txs.payUni"), ("Ezra claims the gift", "txs.ezraClaim"), ("origin: declare split", "txs.declareSplit"),
            ("naive market liquidates Chidi", "txs.naiveLiquidation")]),
        ("Bridge with delivery delay", "bridge", [("origin: burn (Base)", "originBurnTx"), ("reaction: mint requested (Lasna)", "reactiveMintRequestTx"),
                                                   ("callback: mint (Unichain)", "callbackMintTx"), ("ack seen (Lasna)", "ackTx")]),
        ("Dividend, holder mid-bridge", "div", [("origin: declare (Base)", "txs.declare"), ("reaction: cut + fund (Lasna)", "reactive.fundRequestTxs[0]"),
                                                ("callback/pay (Unichain)", "txs.pushPayUni1")]),
        ("Collateral (Rights)", "coll", [("origin: declare", "txs.declare"), ("reaction: fund", "reactive.fundRequestTxs[0]"), ("pay", "txs.pushPay")]),
        ("Mandate repays Aave", "mand", [("origin: declare", "txs.declare"), ("reaction: pay command", "reactive.payRequested[0].tx"), ("callback: pay + Aave repay", "payTx.hash")]),
        ("Watchdog recovery", "wd", [("origin: declare", "txs.declare"), ("reaction: fund", "lasna.fundRequested[0].tx"), ("watchdog resend 2", "lasna.watchdogResend[0].tx"),
                                     ("watchdog resend 3", "lasna.watchdogResend[1].tx"), ("callback: funded once", "base.fundedLogs[0].tx")]),
        ("10-for-1 split", "split", [("origin: declare", "declareTx"), ("reaction: prepare", "commandsAndAcks[0].requestTx"), ("prepare ack Base", "commandsAndAcks[0].ackTx"),
                                     ("reaction: commit", "commandsAndAcks[2].requestTx"), ("commit ack Base", "commandsAndAcks[2].ackTx"), ("commit ack Unichain", "commandsAndAcks[3].ackTx"),
                                     ("reaction: resume", "commandsAndAcks[4].requestTx"), ("naive market liquidates", "naiveLiquidationTx")]),
        ("Rights adapters + Claims", "rights", [("origin: declare", "txs.declare"), ("sold after record date", "txs.hanaSellsAfterRecordDate"), ("gift claimed", "txs.ezraClaim")]),
        ("Reinvest + savings", "opt", [("origin: declare", "txs.declare"), ("ex-dividend (Base)", "exDividendLive.tx"), ("callback: pay + mandate", "txs.pay")]),
        ("Fixed-rate lock (P2)", "swap", [("open", "txs.openA"), ("agent settle request (Lasna)", "agentSettleRequests[0].tx"), ("settled k=1 (Base)", "settled[0].tx")]),
        ("Netting (P2)", "net", [("request Base→Uni", "requests.baseToUni150"), ("request Uni→Base", "requests.uniToBase100"), ("agent batch (Lasna)", "netted[0].tx"),
                                 ("settle Base", "baseSettled[0].tx"), ("settle Unichain", "uniSettled[0].tx")]),
    ]
    for title, key, steps in loops:
        f, d = R[key]
        out.append(f"### {title} — `{f}`")
        for label, path in steps:
            out.append(f"- {label}: {T(key, path)}")
        out.append("")

    out += ["## Invariant values (from run files)", ""]
    f, d = R["bridge"]
    if f:
        for s in d.get("samples", []):
            out.append(f"- `{f}` Lasna t={s['lasnaTs']}: {int(s['supplyBase'])/1e18:g} + {int(s['supplyUni'])/1e18:g} + {int(s['inTransit'])/1e18:g} = {int(s['total'])/1e18:g}, holds {s['holds']}")
    for key in ("div", "coll", "rights"):
        f, d = R[key]
        for b in d.get("reactive", {}).get("dividendBalance", []):
            out.append(f"- `{f}` dividend: total {int(b['total'])/1e6:g} = allocated {int(b['allocated'])/1e6:g} + withheld {int(b['withheld'])/1e6:g} + residual {int(b['residual'])/1e6:g} kUSD")
    out.append("")

    out += ["## Latency", ""]
    # every complete sample (all four timestamps) from every latency run on the current deployment, including runs
    # set aside because the Register ran out of fees part-way (only transfers that completed before the outage)
    files = sorted(glob.glob(os.path.join(EV, "latency-bridge-*.json")) + glob.glob(os.path.join(EV, "aborted", "latency-bridge-*.json")))
    cur = json.load(open(os.path.join(EV, "deploy-phase10.json"), encoding="utf-8"))["lasna"]["register"].lower()
    batches, samples, bias, delay = [], [], None, 30
    for fp in files:
        d = json.load(open(fp, encoding="utf-8"))
        if str(d.get("register", "")).lower() != cur:
            continue
        full = [r for r in d["runs"] if all(k in r for k in ("t0", "t1", "t2", "t3"))]
        batches.append((os.path.relpath(fp, ROOT).replace(os.sep, "/"), d["n"], len(full)))
        samples += full
        bias = d["clockBiasSeconds"]
        delay = d["configuredDelay"]
    if samples:
        def row(name, xs):
            return f"| {name} | {len(xs)} | {pct(xs, 50):.1f} | {pct(xs, 95):.1f} | {max(xs)} |"
        out += [f"{len(samples)} complete Base → Unichain bridge transfers on the current deployment (configured bridge delay {delay} s), from these runs:", ""]
        for b, n, k in batches:
            note = " (set aside: the Register ran out of fees part-way; only transfers completed before that are used)" if "aborted" in b else ""
            out.append(f"- `{b}`: {k} of {n} complete{note}")
        out += ["", "Hops are measured on three clocks: Base block time (origin), Lasna block time (reaction), Unichain block time "
                "(destination). A hop between two chains mixes their clocks.", "",
                "| Hop | n | p50 (s) | p95 (s) | max (s) |", "|---|---|---|---|---|",
                row("A: Base burn → Lasna TransferQueued (origin → reaction)", [r["t1"] - r["t0"] for r in samples]),
                row("B: Lasna queued → MintRequested (includes the configured delay)", [r["t2"] - r["t1"] for r in samples]),
                row("B − delay: scheduling overhead (Cron10 tick granularity)", [r["t2"] - r["t1"] - delay for r in samples]),
                row("C: Lasna MintRequested → Unichain BridgeMint (reaction → callback)", [r["t3"] - r["t2"] for r in samples]),
                row("End to end: Base burn → Unichain mint", [r["t3"] - r["t0"] for r in samples]),
                row("End to end − delay", [r["t3"] - r["t0"] - delay for r in samples])]
        out += ["", "**Clock bias** (chain head timestamp − this machine's clock, seconds, sampled before and after the latest run; "
                "block timestamps are whole seconds, so each clock also carries up to 1 s of truncation):", ""]
        for c in ("base", "uni", "lasna"):
            out.append(f"- {c}: before {bias['before'][c]} s, after {bias['after'][c]} s")
        out += ["", "Every latency is a difference of block timestamps; this machine's clock is used only for the bias check. "
                "Hop A can read −1 s because the Base and Lasna clocks differ by about a second."]
    else:
        out.append("No latency run on the current deployment.")
    out.append("")
    return "\n".join(out)


open(os.path.join(ROOT, "docs", "CLAIMS.md"), "w", encoding="utf-8").write(claims_md())
open(os.path.join(ROOT, "docs", "JUDGE.md"), "w", encoding="utf-8").write(judge_md())
if errors:
    print("ERRORS:\n" + "\n".join(errors))
    sys.exit(1)
print("wrote docs/CLAIMS.md and docs/JUDGE.md")
