"use client";

import { useEffect, useState } from "react";
import { createPortal } from "react-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { WagmiProvider, createConfig, http, useAccount, useConnect, useDisconnect, useSwitchChain, type Connector } from "wagmi";
import { injected } from "wagmi/connectors";
import { baseSepolia, unichainSepolia } from "wagmi/chains";

export const wagmiConfig = createConfig({
  chains: [baseSepolia, unichainSepolia],
  // every installed browser wallet announces itself (EIP-6963) and is listed in the picker; injected() is the fallback
  multiInjectedProviderDiscovery: true,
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

/** The wallets this browser has: the ones that announced themselves, or the generic one if none did. */
function useWallets() {
  const { connectors } = useConnect();
  const named = connectors.filter((c) => c.id !== "injected");
  return named.length ? named : connectors;
}

/**
 * "Connect wallet" button that opens a list of every wallet installed in this browser,
 * so the person picks MetaMask, Zerion, Rabby, ... instead of whichever grabbed window.ethereum.
 */
export function WalletPicker({ className, label = "Connect wallet" }: { className?: string; label?: string }) {
  const { connect, error, isPending } = useConnect();
  const wallets = useWallets();
  const [open, setOpen] = useState(false);
  const [noWallet, setNoWallet] = useState(false);
  const [ready, setReady] = useState(false);
  useEffect(() => setReady(true), []);

  const pick = (c: Connector) => {
    setOpen(false);
    connect({ connector: c });
  };

  return (
    <>
      <button
        type="button"
        className={className}
        onClick={() => {
          const onlyGeneric = wallets.every((c) => c.id === "injected");
          if (!wallets.length || (onlyGeneric && !(window as unknown as { ethereum?: unknown }).ethereum)) return setNoWallet(true);
          setOpen(true);
        }}
      >
        {isPending ? "Connecting…" : label}
      </button>
      {noWallet && <p className="mt-2 text-sm text-rose-600">No wallet found in this browser. Install a browser wallet such as MetaMask, then reload.</p>}
      {error && <p className="mt-2 text-sm text-rose-600">{error.message.split("\n")[0]}</p>}
      {open &&
        ready &&
        createPortal(
          <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4" onClick={() => setOpen(false)}>
            <div className="w-full max-w-sm rounded-3xl bg-white p-6 text-[#16181d] shadow-xl" onClick={(e) => e.stopPropagation()}>
              <div className="mb-1 flex items-center justify-between">
                <p className="text-lg font-semibold">Choose a wallet</p>
                <button type="button" onClick={() => setOpen(false)} className="rounded-full px-2 text-xl leading-none text-black/40 hover:text-black" aria-label="Close">
                  ×
                </button>
              </div>
              <p className="mb-4 text-sm text-black/50">Wallets installed in this browser.</p>
              <div className="flex flex-col gap-2">
                {wallets.map((c) => (
                  <button
                    type="button"
                    key={c.uid}
                    onClick={() => pick(c)}
                    className="flex items-center gap-3 rounded-2xl border border-black/10 bg-[#f4f3ef] px-4 py-3 text-left font-medium hover:border-black/30"
                  >
                    {c.icon ? (
                      // eslint-disable-next-line @next/next/no-img-element
                      <img src={c.icon} alt="" className="h-7 w-7 rounded-lg" />
                    ) : (
                      <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-black/10 text-xs">W</span>
                    )}
                    {c.id === "injected" ? "Browser wallet" : c.name}
                  </button>
                ))}
              </div>
            </div>
          </div>,
          document.body,
        )}
    </>
  );
}

/** The connected address, with a menu to disconnect (and so pick a different wallet). */
export function ConnectedBadge() {
  const { address, connector } = useAccount();
  const { disconnect } = useDisconnect();
  return (
    <span className="flex items-center gap-2">
      <span className="flex items-center gap-2 rounded-full bg-emerald-50 px-4 py-2 text-sm text-emerald-800">
        {connector?.icon && (
          // eslint-disable-next-line @next/next/no-img-element
          <img src={connector.icon} alt="" className="h-4 w-4 rounded" />
        )}
        ● {address?.slice(0, 6)}…{address?.slice(-4)}
      </span>
      <button type="button" onClick={() => disconnect()} className="rounded-full border border-black/15 px-3 py-2 text-sm text-black/60 hover:border-black/30 hover:text-black">
        Change
      </button>
    </span>
  );
}

/** Connect button for the Advanced pages. */
export function ConnectButton({ label }: { label: string }) {
  void label;
  return (
    <div style={{ marginTop: 8 }}>
      <WalletPicker />
    </div>
  );
}
