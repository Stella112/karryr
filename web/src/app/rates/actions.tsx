"use client";

import { useState } from "react";
import { useWriteContract } from "wagmi";
import { parseAbi, parseUnits } from "viem";
import { OnChain, TxStatus, Wallet } from "@/lib/wallet";

const abi = parseAbi([
  "function open(uint256 notional, uint256 fixedBps, uint256 period, uint256 periods, uint256 maintenance, uint256 margin) returns (uint256)",
  "function accept(uint256 id, uint256 margin)",
  "function topUp(uint256 id, uint256 side, uint256 amount)",
]);
const erc20 = parseAbi(["function approve(address,uint256) returns (bool)"]);

export default function RateActions(props: { swap: `0x${string}`; kusd: `0x${string}` }) {
  return (
    <Wallet>
      <Inner {...props} />
    </Wallet>
  );
}

function Inner({ swap, kusd }: { swap: `0x${string}`; kusd: `0x${string}` }) {
  const { writeContract, data: hash, error, isPending } = useWriteContract();
  const [notional, setNotional] = useState("10000");
  const [fixed, setFixed] = useState("4");
  const [period, setPeriod] = useState("120");
  const [periods, setPeriods] = useState("3");
  const [margin, setMargin] = useState("50");
  const [id, setId] = useState("0");
  const k = (v: string) => parseUnits(v || "0", 6);
  return (
    <div className="card">
      <OnChain chainId={84532} label="Base Sepolia">
        <p className="small">Margins and settlements are in the deployment&apos;s kUSD. Approve first, then open (fixed payer) or accept (floating payer).</p>
        <form className="inline" onSubmit={(e) => e.preventDefault()}>
          <button disabled={isPending} onClick={() => writeContract({ address: kusd, abi: erc20, functionName: "approve", args: [swap, k(margin)] })}>Approve {margin} kUSD</button>
        </form>
        <form className="inline" onSubmit={(e) => e.preventDefault()}>
          <label className="small">notional <input style={{ flex: "0 1 90px" }} value={notional} onChange={(e) => setNotional(e.target.value)} /></label>
          <label className="small">fixed % <input style={{ flex: "0 1 50px" }} value={fixed} onChange={(e) => setFixed(e.target.value)} /></label>
          <label className="small">period s <input style={{ flex: "0 1 60px" }} value={period} onChange={(e) => setPeriod(e.target.value)} /></label>
          <label className="small">periods <input style={{ flex: "0 1 40px" }} value={periods} onChange={(e) => setPeriods(e.target.value)} /></label>
          <label className="small">margin <input style={{ flex: "0 1 70px" }} value={margin} onChange={(e) => setMargin(e.target.value)} /></label>
          <button disabled={isPending} onClick={() => writeContract({ address: swap, abi, functionName: "open", args: [k(notional), BigInt(Math.round(Number(fixed) * 100)), BigInt(period), BigInt(periods), k("1"), k(margin)] })}>Open (pay fixed)</button>
        </form>
        <form className="inline" onSubmit={(e) => e.preventDefault()}>
          <label className="small">swap id <input style={{ flex: "0 1 60px" }} value={id} onChange={(e) => setId(e.target.value)} /></label>
          <button disabled={isPending} onClick={() => writeContract({ address: swap, abi, functionName: "accept", args: [BigInt(id), k(margin)] })}>Accept (pay floating)</button>
          <button disabled={isPending} onClick={() => writeContract({ address: swap, abi, functionName: "topUp", args: [BigInt(id), 0n, k(margin)] })}>Top up fixed side</button>
          <button disabled={isPending} onClick={() => writeContract({ address: swap, abi, functionName: "topUp", args: [BigInt(id), 1n, k(margin)] })}>Top up floating side</button>
        </form>
        <TxStatus hash={hash} error={error} chainId={84532} />
      </OnChain>
    </div>
  );
}
