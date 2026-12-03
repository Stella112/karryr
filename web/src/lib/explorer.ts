// Explorer URL formats checked on 2026-12-04: lasna.reactscan.net/tx/<hash> resolves a known Lasna tx;
// sepolia.uniscan.xyz responds; sepolia.basescan.org is the Etherscan-family Base Sepolia explorer.
export const EXPLORER: Record<number, { name: string; url: string }> = {
  84532: { name: "Basescan", url: "https://sepolia.basescan.org" },
  1301: { name: "Uniscan", url: "https://sepolia.uniscan.xyz" },
  5318007: { name: "Reactscan", url: "https://lasna.reactscan.net" },
};

export const CHAIN_NAME: Record<number, string> = {
  84532: "Base Sepolia",
  1301: "Unichain Sepolia",
  5318007: "Lasna",
};

export function txUrl(chainId: number, hash: string) {
  return `${EXPLORER[chainId].url}/tx/${hash}`;
}

export function addrUrl(chainId: number, addr: string) {
  return `${EXPLORER[chainId].url}/address/${addr}`;
}

export function short(h: string, n = 6) {
  return h && h.length > 2 * n + 2 ? `${h.slice(0, n + 2)}…${h.slice(-n)}` : h;
}
