"use client";

import { useState } from "react";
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
  const { switchChain } = useSwitchChain();
  if (!isConnected) return <ConnectButton label={label} />;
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

/** Connect button that says so when the browser has no wallet, and shows connection errors. */
export function ConnectButton({ label }: { label: string }) {
  const { connect, error } = useConnect();
  const [noWallet, setNoWallet] = useState(false);
  return (
    <>
      <button
        style={{ marginTop: 8 }}
        onClick={() => {
          if (!(window as unknown as { ethereum?: unknown }).ethereum) return setNoWallet(true);
          connect({ connector: injected() });
        }}
      >
        Connect wallet
      </button>
      {noWallet && <p className="small bad">No wallet found in this browser. Install a browser wallet such as MetaMask, add {label}, then reload.</p>}
      {error && <p className="small bad">{error.message.split("\n")[0]}</p>}
    </>
  );
}
