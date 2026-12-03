"""KARRYR issuer console report (P2): cross-chain cap table at the record date and paid-versus-owed, as CSV.

Usage:  python contracts/script/report/issuer_report.py <deploy-json> <actionId>
Needs a v4+ deployment (Payout.beneficiaries / claimOf). Reads only from chain (cast call), using RPC URLs from .env (never printed). Writes
  evidence/issuer-report-<deploy>-a<id>-captable.csv   chain, beneficiary, holder (custodian or self), raw shares at rt,
                                                        display shares, kind
  evidence/issuer-report-<deploy>-a<id>-payments.csv   chain, beneficiary, owed, paid flag, paid amount, outstanding
and prints totals that must reconcile with the Register's DividendBalance.
"""
import csv, json, os, subprocess, sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
env = {}
for line in open(os.path.join(ROOT, ".env"), encoding="utf-8"):
    line = line.strip().replace("\r", "")
    if line and not line.startswith("#") and "=" in line:
        k, v = line.split("=", 1)
        env[k] = v
RPC = {84532: env["BASE_SEPOLIA_RPC"], 1301: env["UNICHAIN_SEPOLIA_RPC"], 5318007: env["LASNA_RPC"]}
NAME = {84532: "Base Sepolia", 1301: "Unichain Sepolia"}


def call(chain, to, sig, *args):
    out = subprocess.check_output(["cast", "call", to, sig, *[str(a) for a in args], "--rpc-url", RPC[chain]], text=True)
    return [l.split()[0] for l in out.strip().splitlines()]


def calla(chain, to, sig, *args):  # address[] result
    out = subprocess.check_output(["cast", "call", to, sig, *[str(a) for a in args], "--rpc-url", RPC[chain]], text=True).strip()
    out = out.strip("[]")
    return [a.strip() for a in out.split(",") if a.strip()]


def main():
    dep_path, aid = sys.argv[1], int(sys.argv[2])
    d = json.load(open(dep_path, encoding="utf-8"))
    reg = d["lasna"]["register"]
    div = call(5318007, reg, "divs(uint256)(uint8,uint8,uint256,uint256,uint256,int256,int256,int256,int256,uint256)", aid)
    state, aps_raw, rt = int(div[0]), int(div[2]), int(div[3])
    total, allocated, withheld, residual = (int(x) for x in div[5:9])
    try:
        mult = int(call(5318007, reg, "multiplier()(uint256)")[0])
    except subprocess.CalledProcessError:
        mult = 10**18  # Registers before Phase 6 have no splits (multiplier 1)
    cust_names = {}
    for side in ("baseSepolia", "unichainSepolia"):
        if d[side].get("lending"):
            cust_names[d[side]["lending"].lower()] = "lending collateral"
    for k, n in (("vesting", "vesting grant"), ("claimLink", "claim link (held)"), ("vault", "vault shares")):
        if "rights" in d:
            cust_names[d["rights"][k].lower()] = n

    cap, pay = [], []
    owed_sum = paid_sum = 0
    for chain, side in ((84532, "baseSepolia"), (1301, "unichainSepolia")):
        payout, stock = d[side]["payout"], d[side]["stock"]
        supply_rt = int(call(chain, stock, "rawTotalSupplyAt(uint256)(uint256)", rt)[0])
        bens = calla(chain, payout, "beneficiaries(uint256)(address[])", aid)
        for b in bens:
            _, owed, paid = call(chain, payout, "claimOf(uint256,address)(uint256,uint256,bool)", aid, b)
            owed = int(owed); paid = paid == "true"
            direct = int(call(chain, stock, "rawBalanceAt(address,uint256)(uint256)", b, rt)[0])
            raw_total = owed * 10**18 // aps_raw if aps_raw else 0  # shares behind the entitlement (floor)
            via = raw_total - direct
            kind = "direct" if via <= 0 else ("direct + custody" if direct > 0 else "custody")
            cap.append([NAME[chain], b, direct, max(via, 0), raw_total, raw_total * mult // 10**18, kind])
            pay.append([NAME[chain], b, owed, "yes" if paid else "no", owed if paid else 0, 0 if paid else owed])
            owed_sum += owed; paid_sum += owed if paid else 0
        cap.append([NAME[chain], "(record-time supply on chain)", supply_rt, "", "", supply_rt * mult // 10**18, "supply"])

    tag = os.path.splitext(os.path.basename(dep_path))[0].replace("deploy-", "")
    base = os.path.join(ROOT, "evidence", f"issuer-report-{tag}-a{aid}")
    with open(base + "-captable.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["chain", "beneficiary", "raw_in_wallet_at_rt", "raw_via_custody_at_rt", "raw_total", "display_shares", "kind"])
        w.writerows(cap)
    with open(base + "-payments.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["chain", "beneficiary", "owed_kusd_base_units", "paid", "paid_amount", "outstanding"])
        w.writerows(pay)
        w.writerow(["TOTAL", "", owed_sum, "", paid_sum, owed_sum - paid_sum])
    print(json.dumps({"actionId": aid, "state": state, "recordTime": rt, "register": {"total": total, "allocated": allocated,
          "withheld": withheld, "residual": residual}, "report": {"owed": owed_sum, "paid": paid_sum, "outstanding": owed_sum - paid_sum},
          "reconciles": owed_sum == allocated, "files": [base + "-captable.csv", base + "-payments.csv"]}))


if __name__ == "__main__":
    main()
