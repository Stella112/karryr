"use client";

import { useState } from "react";
import { useAccount, useWriteContract } from "wagmi";
import { parseAbi, parseUnits } from "viem";
import { OnChain, TxStatus, Wallet } from "@/lib/wallet";

const stockAbi = parseAbi(["function approve(address,uint256) returns (bool)"]);
const lendingAbi = parseAbi(["function deposit(uint256)", "function borrow(uint256)", "function withdraw(uint256)"]);
const mandatesAbi = parseAbi([
  "function setMandate(uint16 repayBps, uint16 reinvestBps, uint16 savingsBps, address savingsTo)",
  "function clearMandate()",
  "function setReinvestMaxPrice(uint256)",
]);
const bridgeAbi = parseAbi(["function bridge(uint256 amountRaw, uint256 dstChainId, address recipient) returns (bytes32)"]);
const relayAbi = parseAbi(["function setRemote(bool on)"]);
const payoutAbi = parseAbi(["function setPayTo(address destination)"]);

type Side = { stock: `0x${string}`; bridge: `0x${string}`; lending: `0x${string}`; payout: `0x${string}` };
type Props = { base: Side; uni: Side; mandates?: `0x${string}`; relay?: `0x${string}`; symbol?: string };

export default function HolderActions(props: Props) {
  return (
    <Wallet>
      <Inner {...props} />
    </Wallet>
  );
}

const ZERO = "0x0000000000000000000000000000000000000000" as const;

function Inner({ base, uni, mandates, relay, symbol }: Props) {
  const { address } = useAccount();
  const { writeContract, data: hash, error, isPending } = useWriteContract();
  const [chain, setChain] = useState<number>(84532);
  const side = chain === 84532 ? base : uni;
  const [shares, setShares] = useState("10");
  const [to, setTo] = useState("");
  const [borrow, setBorrow] = useState("100");
  const [repay, setRepay] = useState("100");
  const [reinvest, setReinvest] = useState("0");
  const [save, setSave] = useState("0");
  const [saveTo, setSaveTo] = useState("");
  const [maxPrice, setMaxPrice] = useState("");
  const [payTo, setPayTo] = useState("");
  const raw = () => parseUnits(shares || "0", 18);
  const bps = (v: string) => Math.round(Number(v || 0) * 100);
  const w = (args: Parameters<typeof writeContract>[0]) => writeContract({ ...args, chainId: chain } as Parameters<typeof writeContract>[0]);

  return (
    <div className="card">
      <form className="inline" onSubmit={(e) => e.preventDefault()}>
        <label className="small">Chain{" "}
          <select value={chain} onChange={(e) => setChain(Number(e.target.value))}>
            <option value={84532}>Base Sepolia</option>
            <option value={1301}>Unichain Sepolia</option>
          </select>
        </label>
      </form>
      <OnChain chainId={chain} label={chain === 84532 ? "Base Sepolia" : "Unichain Sepolia"}>
        <div className="k">Wallet {address}</div>

        <h2 style={{ fontSize: 15 }}>Bridge</h2>
        <form className="inline" onSubmit={(e) => e.preventDefault()}>
          <label className="small">{symbol ?? "kAAPL"} (raw) <input style={{ flex: "0 1 110px" }} value={shares} onChange={(e) => setShares(e.target.value)} /></label>
          <input placeholder="recipient on the other chain (default: you)" value={to} onChange={(e) => setTo(e.target.value)} />
          <button disabled={isPending} onClick={() => w({ address: side.bridge, abi: bridgeAbi, functionName: "bridge", args: [raw(), BigInt(chain === 84532 ? 1301 : 84532), ((to || address) as `0x${string}`)] })}>
            Bridge to {chain === 84532 ? "Unichain" : "Base"}
          </button>
        </form>

        <h2 style={{ fontSize: 15 }}>Collateral (KARRYR lending)</h2>
        <form className="inline" onSubmit={(e) => e.preventDefault()}>
          <button disabled={isPending} onClick={() => w({ address: side.stock, abi: stockAbi, functionName: "approve", args: [side.lending, raw()] })}>1. Approve</button>
          <button disabled={isPending} onClick={() => w({ address: side.lending, abi: lendingAbi, functionName: "deposit", args: [raw()] })}>2. Deposit {shares} as collateral</button>
          <button disabled={isPending} onClick={() => w({ address: side.lending, abi: lendingAbi, functionName: "withdraw", args: [raw()] })}>Withdraw</button>
          <label className="small">kUSD <input style={{ flex: "0 1 100px" }} value={borrow} onChange={(e) => setBorrow(e.target.value)} /></label>
          <button disabled={isPending} onClick={() => w({ address: side.lending, abi: lendingAbi, functionName: "borrow", args: [parseUnits(borrow || "0", 6)] })}>Borrow</button>
        </form>

        <h2 style={{ fontSize: 15 }}>Claims destination</h2>
        <form className="inline" onSubmit={(e) => e.preventDefault()}>
          <input placeholder="pay my dividends on this chain to… (empty = my wallet)" value={payTo} onChange={(e) => setPayTo(e.target.value)} />
          <button disabled={isPending} onClick={() => w({ address: side.payout, abi: payoutAbi, functionName: "setPayTo", args: [((payTo || ZERO) as `0x${string}`)] })}>Set destination</button>
        </form>

        {chain === 84532 && mandates && (
          <>
            <h2 style={{ fontSize: 15 }}>Mandate (Base: repay Aave / reinvest / save)</h2>
            <form className="inline" onSubmit={(e) => e.preventDefault()}>
              <label className="small">repay % <input style={{ flex: "0 1 56px" }} value={repay} onChange={(e) => setRepay(e.target.value)} /></label>
              <label className="small">reinvest % <input style={{ flex: "0 1 56px" }} value={reinvest} onChange={(e) => setReinvest(e.target.value)} /></label>
              <label className="small">savings % <input style={{ flex: "0 1 56px" }} value={save} onChange={(e) => setSave(e.target.value)} /></label>
              <input placeholder="savings address (if savings > 0)" value={saveTo} onChange={(e) => setSaveTo(e.target.value)} />
              <button disabled={isPending} onClick={() => w({ address: mandates, abi: mandatesAbi, functionName: "setMandate", args: [bps(repay), bps(reinvest), bps(save), ((saveTo || ZERO) as `0x${string}`)] })}>Set mandate</button>
              <button disabled={isPending} onClick={() => w({ address: mandates, abi: mandatesAbi, functionName: "clearMandate" })}>Pause (clear)</button>
            </form>
            <form className="inline" onSubmit={(e) => e.preventDefault()}>
              <label className="small">reinvest price limit, kUSD/share <input style={{ flex: "0 1 90px" }} value={maxPrice} onChange={(e) => setMaxPrice(e.target.value)} /></label>
              <button disabled={isPending} onClick={() => w({ address: mandates, abi: mandatesAbi, functionName: "setReinvestMaxPrice", args: [parseUnits(maxPrice || "0", 6)] })}>Set limit</button>
            </form>
          </>
        )}
        {chain === 1301 && relay && (
          <>
            <h2 style={{ fontSize: 15 }}>Cross-chain mandate (Unichain dividends run your Base mandate)</h2>
            <form className="inline" onSubmit={(e) => e.preventDefault()}>
              <button disabled={isPending} onClick={() => w({ address: relay, abi: relayAbi, functionName: "setRemote", args: [true] })}>Opt in</button>
              <button disabled={isPending} onClick={() => w({ address: relay, abi: relayAbi, functionName: "setRemote", args: [false] })}>Opt out</button>
            </form>
          </>
        )}
        <TxStatus hash={hash} error={error} chainId={chain} />
      </OnChain>
    </div>
  );
}
