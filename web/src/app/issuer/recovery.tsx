"use client";

import { useState } from "react";
import { useWriteContract } from "wagmi";
import { parseAbi } from "viem";
import { OnChain, TxStatus, Wallet } from "@/lib/wallet";

const stockAbi = parseAbi(["function syncSupply()", "function syncHolder(address holder)"]);
const bridgeAbi = parseAbi(["function replayBurn(bytes32 transferId)", "function replayMint(bytes32 transferId)"]);

type Side = { stock: `0x${string}`; bridge: `0x${string}` };

/** Permissionless recovery: re-emit events Reactive dropped while a reactive contract was out of funds. */
export default function Recovery(props: { base: Side; uni: Side }) {
  return (
    <Wallet>
      <Inner {...props} />
    </Wallet>
  );
}

function Inner({ base, uni }: { base: Side; uni: Side }) {
  const { writeContract, data: hash, error, isPending } = useWriteContract();
  const [chain, setChain] = useState(84532);
  const [tid, setTid] = useState("");
  const [holder, setHolder] = useState("");
  const side = chain === 84532 ? base : uni;
  const go = (args: Parameters<typeof writeContract>[0]) => writeContract({ ...args, chainId: chain } as Parameters<typeof writeContract>[0]);
  return (
    <div className="card">
      <div className="k">Recovery (anyone may call)</div>
      <form className="inline" onSubmit={(e) => e.preventDefault()}>
        <select value={chain} onChange={(e) => setChain(Number(e.target.value))}>
          <option value={84532}>Base Sepolia</option>
          <option value={1301}>Unichain Sepolia</option>
        </select>
      </form>
      <OnChain chainId={chain} label={chain === 84532 ? "Base Sepolia" : "Unichain Sepolia"}>
        <form className="inline" onSubmit={(e) => e.preventDefault()}>
          <input placeholder="transferId (0x…64)" value={tid} onChange={(e) => setTid(e.target.value)} />
          <button disabled={isPending} onClick={() => go({ address: side.bridge, abi: bridgeAbi, functionName: "replayBurn", args: [tid as `0x${string}`] })}>Replay burn</button>
          <button disabled={isPending} onClick={() => go({ address: side.bridge, abi: bridgeAbi, functionName: "replayMint", args: [tid as `0x${string}`] })}>Replay mint</button>
        </form>
        <form className="inline" onSubmit={(e) => e.preventDefault()}>
          <button disabled={isPending} onClick={() => go({ address: side.stock, abi: stockAbi, functionName: "syncSupply" })}>Resync supply</button>
          <input placeholder="holder address" value={holder} onChange={(e) => setHolder(e.target.value)} />
          <button disabled={isPending} onClick={() => go({ address: side.stock, abi: stockAbi, functionName: "syncHolder", args: [holder as `0x${string}`] })}>Resync holder</button>
        </form>
        <p className="small">Or run <code>contracts/script/recovery/recover.py</code>, which finds every missed transfer and does all of this.</p>
        <TxStatus hash={hash} error={error} chainId={chain} />
      </OnChain>
    </div>
  );
}
