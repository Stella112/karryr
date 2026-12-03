"use client";

import { useState } from "react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { WagmiProvider, createConfig, http, useAccount, useConnect, useSwitchChain, useWriteContract } from "wagmi";
import { injected } from "wagmi/connectors";
import { baseSepolia } from "wagmi/chains";
import { parseAbi, parseUnits } from "viem";

const config = createConfig({ chains: [baseSepolia], connectors: [injected()], transports: { [baseSepolia.id]: http() } });
const qc = new QueryClient();
const stockAbi = parseAbi(["function approve(address,uint256) returns (bool)"]);
const lendingAbi = parseAbi(["function deposit(uint256)", "function borrow(uint256)", "function repay(address,uint256)", "function withdraw(uint256)"]);
const mandatesAbi = parseAbi(["function setMandate(uint16 repayBps, uint16 reinvestBps, uint16 savingsBps, address savingsTo)", "function clearMandate()"]);

type Props = { stock: `0x${string}`; lending: `0x${string}`; mandates?: `0x${string}` };

export default function HolderActions(props: Props) {
  return (
    <WagmiProvider config={config}>
      <QueryClientProvider client={qc}>
        <Inner {...props} />
      </QueryClientProvider>
    </WagmiProvider>
  );
}

function Inner({ stock, lending, mandates }: Props) {
  const { address, chainId, isConnected } = useAccount();
  const { connect } = useConnect();
  const { switchChain } = useSwitchChain();
  const { writeContract, data: hash, error, isPending } = useWriteContract();
  const [shares, setShares] = useState("10");
  const [borrow, setBorrow] = useState("100");
  const [repay, setRepay] = useState("100");
  const [reinvest, setReinvest] = useState("0");
  const [save, setSave] = useState("0");
  const [saveTo, setSaveTo] = useState("");

  if (!isConnected) return <button onClick={() => connect({ connector: injected() })}>Connect wallet (Base Sepolia)</button>;
  if (chainId !== baseSepolia.id) return <button onClick={() => switchChain({ chainId: baseSepolia.id })}>Switch to Base Sepolia</button>;
  const raw = () => parseUnits(shares || "0", 18); // 1:1 raw while the multiplier is 1; deposit takes raw units
  const bps = (v: string) => Math.round(Number(v || 0) * 100);
  return (
    <div className="card">
      <div className="k">Your wallet: {address}</div>
      <p className="small">Base Sepolia. KARRYR lending market and mandates. Each button sends one transaction from your wallet.</p>
      <form className="inline" onSubmit={(e) => e.preventDefault()}>
        <label className="small">kAAPL (raw) <input style={{ flex: "0 1 110px" }} value={shares} onChange={(e) => setShares(e.target.value)} /></label>
        <button disabled={isPending} onClick={() => writeContract({ address: stock, abi: stockAbi, functionName: "approve", args: [lending, raw()] })}>1. Approve</button>
        <button disabled={isPending} onClick={() => writeContract({ address: lending, abi: lendingAbi, functionName: "deposit", args: [raw()] })}>2. Deposit as collateral</button>
        <button disabled={isPending} onClick={() => writeContract({ address: lending, abi: lendingAbi, functionName: "withdraw", args: [raw()] })}>Withdraw</button>
      </form>
      <form className="inline" onSubmit={(e) => e.preventDefault()}>
        <label className="small">kUSD <input style={{ flex: "0 1 110px" }} value={borrow} onChange={(e) => setBorrow(e.target.value)} /></label>
        <button disabled={isPending} onClick={() => writeContract({ address: lending, abi: lendingAbi, functionName: "borrow", args: [parseUnits(borrow || "0", 6)] })}>Borrow kUSD</button>
      </form>
      {mandates && (
        <form className="inline" onSubmit={(e) => e.preventDefault()}>
          <label className="small">repay Aave % <input style={{ flex: "0 1 60px" }} value={repay} onChange={(e) => setRepay(e.target.value)} /></label>
          <label className="small">reinvest % <input style={{ flex: "0 1 60px" }} value={reinvest} onChange={(e) => setReinvest(e.target.value)} /></label>
          <label className="small">savings % <input style={{ flex: "0 1 60px" }} value={save} onChange={(e) => setSave(e.target.value)} /></label>
          <input placeholder="savings address (if savings > 0)" value={saveTo} onChange={(e) => setSaveTo(e.target.value)} />
          <button
            disabled={isPending}
            onClick={() =>
              writeContract({
                address: mandates,
                abi: mandatesAbi,
                functionName: "setMandate",
                args: [bps(repay), bps(reinvest), bps(save), (saveTo || "0x0000000000000000000000000000000000000000") as `0x${string}`],
              })
            }
          >
            Set mandate
          </button>
          <button disabled={isPending} onClick={() => writeContract({ address: mandates, abi: mandatesAbi, functionName: "clearMandate" })}>Clear</button>
        </form>
      )}
      {hash && <p className="small mono">sent <a href={`https://sepolia.basescan.org/tx/${hash}`} target="_blank">{hash}</a> — refresh to see it reflected.</p>}
      {error && <p className="small bad">{error.message.split("\n")[0]}</p>}
    </div>
  );
}
