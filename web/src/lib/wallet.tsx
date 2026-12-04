"use client";

import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { WagmiProvider, createConfig, http, useAccount, useConnect, useSwitchChain } from "wagmi";
import { injected } from "wagmi/connectors";
import { baseSepolia, unichainSepolia } from "wagmi/chains";

export const wagmiConfig = createConfig({
  chains: [baseSepolia, unichainSepolia],
  connectors: [injected()],
  transports: { [baseSepolia.id]: http(), [unichainSepolia.id]: http() },
});
const qc = new QueryClient();

export function Wallet({ children }: { children: React.ReactNode }) {
  return (
    <WagmiProvider config={wagmiConfig}>
      <QueryClientProvider client={qc}>{children}</QueryClientProvider>
    </WagmiProvider>
  );
}

/** Renders children once a wallet is connected on `chainId`; otherwise a connect / switch button. */
export function OnChain({ chainId, label, children }: { chainId: number; label: string; children: React.ReactNode }) {
  const { isConnected, chainId: cur } = useAccount();
  const { connect } = useConnect();
  const { switchChain } = useSwitchChain();
  if (!isConnected) return <button onClick={() => connect({ connector: injected() })}>Connect wallet</button>;
  if (cur !== chainId) return <button onClick={() => switchChain({ chainId })}>Switch to {label}</button>;
  return <>{children}</>;
}

export function TxStatus({ hash, error, chainId }: { hash?: string; error: Error | null; chainId: number }) {
  const ex = chainId === 1301 ? "https://sepolia.uniscan.xyz" : "https://sepolia.basescan.org";
  return (
    <>
      {hash && <p className="small mono">sent <a href={`${ex}/tx/${hash}`} target="_blank">{hash}</a> — refresh to see it reflected.</p>}
      {error && <p className="small bad">{error.message.split("\n")[0]}</p>}
    </>
  );
}
