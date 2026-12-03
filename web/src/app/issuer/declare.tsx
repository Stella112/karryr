"use client";

import { useState } from "react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { WagmiProvider, createConfig, http, useAccount, useConnect, useSwitchChain, useWriteContract } from "wagmi";
import { injected } from "wagmi/connectors";
import { baseSepolia } from "wagmi/chains";
import { parseAbi } from "viem";

const config = createConfig({ chains: [baseSepolia], connectors: [injected()], transports: { [baseSepolia.id]: http() } });
const qc = new QueryClient();
const abi = parseAbi([
  "function declareDividend(uint256 amountPerShare, uint256 recordTime, uint256 payTime) returns (uint256)",
  "function declareSplit(uint256 ratioNum, uint256 ratioDen, uint256 effectiveTime) returns (uint256)",
]);

export default function Declare(props: { issuer: `0x${string}`; owner: string }) {
  return (
    <WagmiProvider config={config}>
      <QueryClientProvider client={qc}>
        <Inner {...props} />
      </QueryClientProvider>
    </WagmiProvider>
  );
}

function Inner({ issuer, owner }: { issuer: `0x${string}`; owner: string }) {
  const { address, chainId, isConnected } = useAccount();
  const { connect } = useConnect();
  const { switchChain } = useSwitchChain();
  const { writeContract, data: hash, error, isPending } = useWriteContract();
  const [aps, setAps] = useState("0.5");
  const [lead, setLead] = useState("75");
  const [ratio, setRatio] = useState("10");
  const isOwner = !!address && address.toLowerCase() === owner.toLowerCase();
  const now = () => BigInt(Math.floor(Date.now() / 1000));

  return (
    <div className="card" style={{ marginBottom: 16 }}>
      <div className="k">Declare (issuer wallet on Base Sepolia)</div>
      {!isConnected ? (
        <button onClick={() => connect({ connector: injected() })} style={{ marginTop: 8 }}>Connect wallet</button>
      ) : chainId !== baseSepolia.id ? (
        <button onClick={() => switchChain({ chainId: baseSepolia.id })} style={{ marginTop: 8 }}>Switch to Base Sepolia</button>
      ) : (
        <>
          <p className="small">
            Connected {address}. {isOwner ? "This wallet owns KarryrIssuer." : "Only the issuer's owner can declare; this wallet will be rejected."}
          </p>
          <form className="inline" onSubmit={(e) => { e.preventDefault(); const rt = now() + BigInt(lead); writeContract({ address: issuer, abi, functionName: "declareDividend", args: [BigInt(Math.round(Number(aps) * 1e6)), rt, rt + 60n] }); }}>
            <label className="small">kUSD per share <input style={{ flex: "0 1 90px" }} value={aps} onChange={(e) => setAps(e.target.value)} /></label>
            <label className="small">record time in (s) <input style={{ flex: "0 1 90px" }} value={lead} onChange={(e) => setLead(e.target.value)} /></label>
            <button disabled={isPending}>Declare dividend</button>
          </form>
          <form className="inline" onSubmit={(e) => { e.preventDefault(); writeContract({ address: issuer, abi, functionName: "declareSplit", args: [BigInt(ratio), 1n, now() + 90n] }); }}>
            <label className="small">split ratio N-for-1 <input style={{ flex: "0 1 90px" }} value={ratio} onChange={(e) => setRatio(e.target.value)} /></label>
            <button disabled={isPending}>Declare split (effective in 90 s)</button>
          </form>
          {hash && <p className="small mono">sent <a href={`https://sepolia.basescan.org/tx/${hash}`} target="_blank">{hash}</a> — refresh to follow the Register.</p>}
          {error && <p className="small bad">{error.message.split("\n")[0]}</p>}
        </>
      )}
    </div>
  );
}
