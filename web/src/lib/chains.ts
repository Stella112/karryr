import "server-only";
import { createPublicClient, defineChain, http, type PublicClient } from "viem";
import { baseSepolia, unichainSepolia } from "viem/chains";

export const BASE = 84532;
export const UNI = 1301;
export const LASNA = 5318007;

export const lasna = defineChain({
  id: LASNA,
  name: "Reactive Lasna",
  nativeCurrency: { name: "lREACT", symbol: "lREACT", decimals: 18 },
  rpcUrls: { default: { http: ["https://lasna-rpc.rnk.dev/"] } },
});

// RPC URLs come from server-side environment variables only (they may carry API keys). Public endpoints are the
// fallback. Nothing here is sent to the browser: every page that reads the chain renders on the server.
function rpc(name: string, fallback: string) {
  return process.env[name] || fallback;
}

const clients: Record<number, PublicClient> = {};

export function client(chainId: number): PublicClient {
  if (!clients[chainId]) {
    const chain = chainId === BASE ? baseSepolia : chainId === UNI ? unichainSepolia : lasna;
    const url =
      chainId === BASE
        ? rpc("BASE_SEPOLIA_RPC", "https://sepolia.base.org")
        : chainId === UNI
          ? rpc("UNICHAIN_SEPOLIA_RPC", "https://sepolia.unichain.org")
          : rpc("LASNA_RPC", "https://lasna-rpc.rnk.dev/");
    clients[chainId] = createPublicClient({ chain, transport: http(url, { retryCount: 3, timeout: chainId === LASNA ? 45_000 : 20_000 }) }) as PublicClient;
  }
  return clients[chainId];
}
