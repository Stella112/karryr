"""Latency harness: N bridge transfers Base -> Unichain on the current deployment, each measured hop by hop.

Per transfer (all hashes recorded):
  t0  Base block time of the BridgeBurn tx                (origin clock)
  t1  Lasna block time of the Register's TransferQueued tx (reactive clock)  hop A: origin -> reaction
  t2  Lasna block time of the Register's MintRequested tx  (after the configured delay + cron)  hop B
  t3  Unichain block time of the BridgeMint tx             (destination clock)  hop C: request -> callback
End to end = t3 - t0 (includes the configured bridge delay); also reported without it.
Clock bias: each chain's head timestamp is compared with this machine's clock before and after the run.
Keys and RPC URLs come from .env and are never printed. Writes evidence/latency-bridge-<time>.json.
Usage: python contracts/script/latency/bridge_latency.py [N=20] [spacing_s=4]
"""
import json, os, subprocess, sys, time, urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
env = {}
for line in open(os.path.join(ROOT, ".env"), encoding="utf-8"):
    line = line.strip().replace("\r", "")
    if line and not line.startswith("#") and "=" in line:
        k, v = line.split("=", 1)
        env[k] = v
RPC = {"base": env["BASE_SEPOLIA_RPC"], "uni": env["UNICHAIN_SEPOLIA_RPC"], "lasna": env["LASNA_RPC"]}
DEPLOY = os.environ.get("DEPLOY_JSON", "deploy-phase10.json")
D = json.load(open(os.path.join(ROOT, "evidence", DEPLOY), encoding="utf-8"))
REG = D["lasna"]["register"]
STOCK_B, BRIDGE_B = D["baseSepolia"]["stock"], D["baseSepolia"]["bridge"]
BRIDGE_U = D["unichainSepolia"]["bridge"]
DELAY = int(D.get("delaySeconds", 30))
ME = env["DEPLOYER_ADDRESS"]


def rpc(chain, method, params):
    for attempt in range(12):
        try:
            req = urllib.request.Request(RPC[chain], data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode(),
                                         headers={"content-type": "application/json", "user-agent": "karryr-latency/1.0"})
            r = json.loads(urllib.request.urlopen(req, timeout=30).read())
            if "error" in r:
                raise RuntimeError(r["error"].get("message"))
            return r["result"]
        except Exception as e:  # noqa: BLE001
            last = e
            time.sleep(min(30, 2 + 2 * attempt))
    raise last


def block_ts(chain, num_hex):
    return int(rpc(chain, "eth_getBlockByNumber", [num_hex, False])["timestamp"], 16)


def head(chain):
    b = rpc(chain, "eth_getBlockByNumber", ["latest", False])
    return int(b["number"], 16), int(b["timestamp"], 16)


def send(chain, to, sig, *args):
    for attempt in range(4):
        p = subprocess.run(["cast", "send", to, sig, *map(str, args), "--private-key", env["DEPLOYER_PRIVATE_KEY"], "--rpc-url", RPC[chain], "--json"],
                           capture_output=True, text=True)
        if p.returncode == 0:
            j = json.loads(p.stdout)
            if int(j["status"], 16) != 1:
                raise RuntimeError(f"tx failed {j['transactionHash']}")
            return j
        if "nonce too low" not in p.stderr:
            raise RuntimeError(p.stderr.strip().splitlines()[-1] if p.stderr else "send failed")
        time.sleep(4)
    raise RuntimeError("send retries exhausted")


def logs(chain, address, topics, frm, to, chunk):
    out, s = [], frm
    while s <= to:
        e = min(s + chunk - 1, to)
        out += rpc(chain, "eth_getLogs", [{"address": address, "topics": topics, "fromBlock": hex(s), "toBlock": hex(e)}])
        s = e + 1
    return out


def topic(sig):
    return subprocess.check_output(["cast", "keccak", sig], text=True).strip()


def clock_bias():
    out = {}
    for c in ("base", "uni", "lasna"):
        local0 = time.time()
        _, ts = head(c)
        local1 = time.time()
        out[c] = round(ts - (local0 + local1) / 2, 2)  # chain head time minus local time (s)
    return out


def pct(xs, p):
    xs = sorted(xs)
    if not xs:
        return None
    k = (len(xs) - 1) * p / 100
    f = int(k)
    return xs[f] if f == len(xs) - 1 else xs[f] + (xs[f + 1] - xs[f]) * (k - f)


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 20
    spacing = float(sys.argv[2]) if len(sys.argv) > 2 else 4
    T_BURN, T_QUEUED, T_REQ, T_MINT = (topic("BridgeBurn(bytes32,address,address,uint256,uint256,uint256,uint256)"),
                                      topic("TransferQueued(bytes32,uint256)"), topic("MintRequested(bytes32,bytes32,uint256)"),
                                      topic("BridgeMint(bytes32,address,uint256,uint256)"))
    bias_before = clock_bias()
    l0, _ = head("lasna")
    u0, _ = head("uni")
    send("base", STOCK_B, "issue(address,uint256)", ME, n * 10**18)
    recips = [subprocess.check_output(["cast", "wallet", "new", "--json"], text=True) for _ in range(n)]
    recips = [(lambda d: (d[0] if isinstance(d, list) else d)["address"])(json.loads(r)["data"]) for r in recips]
    runs = []
    for i, to in enumerate(recips):
        j = send("base", BRIDGE_B, "bridge(uint256,uint256,address)", 10**18, 1301, to)
        burn = next(l for l in j["logs"] if l["topics"][0] == T_BURN)
        tid = burn["topics"][1]
        runs.append({"i": i, "recipient": to, "transferId": tid, "burnTx": j["transactionHash"], "t0": block_ts("base", j["blockNumber"])})
        print(f"burn {i+1}/{n} {j['transactionHash']}", flush=True)
        time.sleep(spacing)
    # wait for every mint (delay + delivery), then collect the Lasna and Unichain sides
    deadline = time.time() + DELAY + 600
    while time.time() < deadline:
        uh, _ = head("uni")
        mints = logs("uni", BRIDGE_U, [T_MINT], u0, uh, 1000)
        got = {m["topics"][1] for m in mints}
        print(f"mints seen {sum(r['transferId'] in got for r in runs)}/{n}", flush=True)
        if all(r["transferId"] in got for r in runs):
            break
        time.sleep(15)
    lh, _ = head("lasna")
    uh, _ = head("uni")
    queued = {l["topics"][1]: l for l in logs("lasna", REG, [T_QUEUED], l0, lh, 9999)}
    reqd = {l["topics"][1]: l for l in logs("lasna", REG, [T_REQ], l0, lh, 9999)}
    mints = {l["topics"][1]: l for l in logs("uni", BRIDGE_U, [T_MINT], u0, uh, 1000)}
    for r in runs:
        q, m, mi = queued.get(r["transferId"]), reqd.get(r["transferId"]), mints.get(r["transferId"])
        if q:
            r["queuedTx"], r["t1"] = q["transactionHash"], block_ts("lasna", q["blockNumber"])
        if m:
            r["mintRequestTx"], r["t2"] = m["transactionHash"], block_ts("lasna", m["blockNumber"])
        if mi:
            r["mintTx"], r["t3"] = mi["transactionHash"], block_ts("uni", mi["blockNumber"])
    bias_after = clock_bias()
    full = [r for r in runs if all(k in r for k in ("t1", "t2", "t3"))]

    def stats(xs):
        return {"n": len(xs), "p50": pct(xs, 50), "p95": pct(xs, 95), "max": max(xs) if xs else None, "min": min(xs) if xs else None}

    hops = {
        "A_origin_to_reaction (Base burn -> Lasna TransferQueued)": stats([r["t1"] - r["t0"] for r in full]),
        "B_reaction_to_request (Lasna queued -> MintRequested; includes the configured delay)": stats([r["t2"] - r["t1"] for r in full]),
        "B_minus_delay (scheduling overhead beyond the delay)": stats([r["t2"] - r["t1"] - DELAY for r in full]),
        "C_request_to_callback (Lasna MintRequested -> Unichain BridgeMint)": stats([r["t3"] - r["t2"] for r in full]),
        "end_to_end (Base burn -> Unichain mint)": stats([r["t3"] - r["t0"] for r in full]),
        "end_to_end_minus_delay": stats([r["t3"] - r["t0"] - DELAY for r in full]),
    }
    out = {"scenario": "latency-bridge-base-to-unichain", "deployment": DEPLOY, "register": REG, "configuredDelay": DELAY,
           "n": n, "complete": len(full), "clockBiasSeconds": {"before": bias_before, "after": bias_after,
           "note": "chain head timestamp minus this machine's clock, sampled once per chain; block timestamps are whole seconds"},
           "hops": hops, "runs": runs}
    path = os.path.join(ROOT, "evidence", f"latency-bridge-{int(time.time())}.json")
    json.dump(out, open(path, "w", encoding="utf-8"), indent=1)
    print(json.dumps(hops, indent=1))
    print("wrote", path)


if __name__ == "__main__":
    main()
