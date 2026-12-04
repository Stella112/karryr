"""Find events KarryrRegister missed and recover them with the permissionless replay / sync calls.

Reactive drops events while a reactive contract is out of funds (observed live 2026-12-04). This script:
  1. lists every BridgeBurn on both chains (eth_getLogs from the deploy block) and every BridgeMint,
  2. asks the Register (xfers) which of them it never saw,
  3. calls KarryrBridge.replayBurn / replayMint for each missed one,
  4. waits for the Register to catch up, then calls KarryrStock.syncSupply on both chains and syncHolder for every
     address involved in a recovered transfer (their RawTransfer events were lost too),
  5. checks the mirror against the chain (supply per chain) and writes evidence/recovery-<time>.json.
It sends only recovery calls; anyone may run it (no special role). Keys/RPCs from .env, never printed.
Usage: python contracts/script/recovery/recover.py [deploy-json=deploy-phase11.json] [extra holder addresses ...]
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
CID = {"base": 84532, "uni": 1301}
DEPLOY = sys.argv[1] if len(sys.argv) > 1 else "deploy-phase11.json"
EXTRA = [a for a in sys.argv[2:]]
D = json.load(open(os.path.join(ROOT, "evidence", DEPLOY), encoding="utf-8"))
REG = D["lasna"]["register"]
SIDE = {"base": D["baseSepolia"], "uni": D["unichainSepolia"]}


def rpc(chain, method, params):
    last = None
    for attempt in range(12):
        try:
            req = urllib.request.Request(RPC[chain], data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode(),
                                         headers={"content-type": "application/json", "user-agent": "karryr-recovery/1.0"})
            r = json.loads(urllib.request.urlopen(req, timeout=30).read())
            if "error" in r:
                raise RuntimeError(r["error"].get("message"))
            return r["result"]
        except Exception as e:  # noqa: BLE001
            last = e
            time.sleep(min(30, 2 + 2 * attempt))
    raise last


def cast(*args):
    for attempt in range(6):
        p = subprocess.run(["cast", *map(str, args)], capture_output=True, text=True)
        if p.returncode == 0:
            return p.stdout.strip()
        time.sleep(3 + 3 * attempt)
    raise RuntimeError(p.stderr.strip().splitlines()[-1] if p.stderr else "cast failed")


def send(chain, to, sig, *args):
    out = cast("send", to, sig, *args, "--private-key", env["DEPLOYER_PRIVATE_KEY"], "--rpc-url", RPC[chain], "--json")
    j = json.loads(out)
    if int(j["status"], 16) != 1:
        raise RuntimeError(f"tx failed {j['transactionHash']}")
    return j["transactionHash"]


def topic(sig):
    return cast("keccak", sig)


def deploy_block(chain):
    tx = SIDE[chain]["txs"]["bridge"]
    return int(rpc(chain, "eth_getTransactionReceipt", [tx])["blockNumber"], 16)


def logs(chain, address, t0):
    head = int(rpc(chain, "eth_blockNumber", []), 16)
    s, out, chunk = deploy_block(chain), [], (200 if chain == "base" else 1000)
    while s <= head:
        e = min(s + chunk - 1, head)
        out += rpc(chain, "eth_getLogs", [{"address": address, "topics": [t0], "fromBlock": hex(s), "toBlock": hex(e)}])
        s = e + 1
    return out


def xfer(tid):
    out = cast("call", REG, "xfers(bytes32)(uint256,uint256,address,address,uint256,uint256,uint256,bool,bool,bool)", tid, "--rpc-url", RPC["lasna"]).splitlines()
    return {"from": out[2].split()[0], "recipient": out[3].split()[0], "burnSeen": out[7].strip() == "true", "mintSeen": out[8].strip() == "true"}


def mirror():
    sup = {c: int(cast("call", REG, "supply(uint256)(int256)", CID[c], "--rpc-url", RPC["lasna"]).split()[0]) for c in CID}
    chain = {c: int(cast("call", SIDE[c]["stock"], "rawTotalSupply()(uint256)", "--rpc-url", RPC[c]).split()[0]) for c in CID}
    it = int(cast("call", REG, "inTransit()(int256)", "--rpc-url", RPC["lasna"]).split()[0])
    tot = int(cast("call", REG, "totalIssued()(int256)", "--rpc-url", RPC["lasna"]).split()[0])
    holds = cast("call", REG, "invariantHolds()(bool)", "--rpc-url", RPC["lasna"]) == "true"
    return {"supplyMirror": {c: str(v) for c, v in sup.items()}, "supplyChain": {c: str(v) for c, v in chain.items()},
            "inTransit": str(it), "totalIssued": str(tot), "invariantHolds": holds,
            "mirrorMatchesChain": all(sup[c] == chain[c] for c in CID)}


def main():
    T_BURN = topic("BridgeBurn(bytes32,address,address,uint256,uint256,uint256,uint256)")
    T_MINT = topic("BridgeMint(bytes32,address,uint256,uint256)")
    before = mirror()
    print("before:", json.dumps(before))
    actions, touched = [], set(a.lower() for a in EXTRA)
    for c in CID:
        for l in logs(c, SIDE[c]["bridge"], T_BURN):
            tid = l["topics"][1]
            x = xfer(tid)
            if not x["burnSeen"]:
                h = send(c, SIDE[c]["bridge"], "replayBurn(bytes32)", tid)
                actions.append({"kind": "replayBurn", "chain": c, "transferId": tid, "originalTx": l["transactionHash"], "replayTx": h})
                print("replayBurn", c, tid[:12], h)
            touched.add("0x" + l["topics"][2][-40:])
        for l in logs(c, SIDE[c]["bridge"], T_MINT):
            tid = l["topics"][1]
            if not xfer(tid)["mintSeen"]:
                h = send(c, SIDE[c]["bridge"], "replayMint(bytes32)", tid)
                actions.append({"kind": "replayMint", "chain": c, "transferId": tid, "originalTx": l["transactionHash"], "replayTx": h})
                print("replayMint", c, tid[:12], h)
            touched.add("0x" + l["topics"][2][-40:])
    # wait until the Register has seen every replayed event
    pending = [a for a in actions]
    deadline = time.time() + 900
    while pending and time.time() < deadline:
        time.sleep(15)
        pending = [a for a in pending if not xfer(a["transferId"])["burnSeen" if a["kind"] == "replayBurn" else "mintSeen"]]
        print(f"waiting for the Register: {len(pending)} replays not yet seen", flush=True)
    # supply and holder resync (the transfers' RawTransfer events were lost with them)
    for c in CID:
        actions.append({"kind": "syncSupply", "chain": c, "tx": send(c, SIDE[c]["stock"], "syncSupply()")})
        for h in sorted(touched):
            if h == "0x" + "0" * 40:
                continue
            bal = int(cast("call", SIDE[c]["stock"], "rawBalanceOf(address)(uint256)", h, "--rpc-url", RPC[c]).split()[0])
            if bal or c == "base":
                actions.append({"kind": "syncHolder", "chain": c, "holder": h, "tx": send(c, SIDE[c]["stock"], "syncHolder(address)", h)})
    time.sleep(60)
    after = mirror()
    print("after:", json.dumps(after))
    out = {"scenario": "recovery-of-dropped-events", "deployment": DEPLOY, "register": REG, "before": before, "actions": actions,
           "replaysNotSeenWithin15min": [a["transferId"] for a in pending], "after": after}
    path = os.path.join(ROOT, "evidence", f"recovery-{int(time.time())}.json")
    json.dump(out, open(path, "w", encoding="utf-8"), indent=1)
    print("wrote", path)


if __name__ == "__main__":
    main()
