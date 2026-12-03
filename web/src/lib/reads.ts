import "server-only";
import { decodeEventLog, parseAbi, parseAbiItem, toEventSelector, type Address, type Hex, type PublicClient } from "viem";
import { BASE, LASNA, UNI, client } from "./chains";

export const registerAbi = parseAbi([
  "function divs(uint256) view returns (uint8 state, uint8 acks, uint256 amountPerShare, uint256 recordTime, uint256 payTime, int256 total, int256 allocated, int256 withheld, int256 residual, uint256 paid)",
  "function splits(uint256) view returns (uint8 state, uint8 acks, uint64 num, uint64 den, uint64 effectiveTime)",
  "function supply(uint256) view returns (int256)",
  "function inTransit() view returns (int256)",
  "function totalIssued() view returns (int256)",
  "function multiplier() view returns (uint256)",
  "function invariantHolds() view returns (bool)",
  "function acked(bytes32) view returns (bool)",
  "function fundCommandId(uint256,uint256) pure returns (bytes32)",
  "function payCommandId(uint256,uint256) pure returns (bytes32)",
  "function splitCommandId(uint256,uint8,uint256) pure returns (bytes32)",
  "function cronOn() view returns (bool)",
]);
export const stockAbi = parseAbi([
  "function balanceOf(address) view returns (uint256)",
  "function rawBalanceOf(address) view returns (uint256)",
  "function multiplier() view returns (uint256)",
  "function paused() view returns (bool)",
  "function rawTotalSupply() view returns (uint256)",
]);
export const erc20Abi = parseAbi(["function balanceOf(address) view returns (uint256)"]);
export const lendingAbi = parseAbi([
  "function collateralRaw(address) view returns (uint256)",
  "function debt(address) view returns (uint256)",
  "function collateralValue(address) view returns (uint256)",
  "function isLiquidatable(address) view returns (bool)",
  "function price() view returns (uint256)",
]);
export const ledgerAbi = parseAbi(["function heldRaw(address) view returns (uint256)"]);
export const mandatesAbi = parseAbi([
  "function mandates(address) view returns (uint16 repayBps, uint16 reinvestBps, uint16 savingsBps, address savingsTo, bool on)",
]);
export const payoutAbi = parseAbi([
  "function beneficiaries(uint256) view returns (address[])",
  "function claimOf(uint256,address) view returns (uint256 chainId, uint256 amount, bool paid)",
]);

export const EV = {
  invariant: parseAbiItem("event Invariant(uint256 indexed actionId, int256 supplyBase, int256 supplyUni, int256 inTransit, int256 total, bool holds)"),
  balance: parseAbiItem("event DividendBalance(uint256 indexed actionId, int256 total, int256 allocated, int256 withheld, int256 residual)"),
  paid: parseAbiItem("event Paid(uint256 indexed actionId, address indexed beneficiary, uint256 amount, uint256 time)"),
  mandate: parseAbiItem("event MandateExecuted(uint256 indexed actionId, address indexed holder, uint256 amount, uint256 repaid, uint256 reinvested, uint256 saved, uint256 residual)"),
  burn: parseAbiItem("event BridgeBurn(bytes32 indexed transferId, address indexed from, address indexed recipient, uint256 amountRaw, uint256 srcChainId, uint256 dstChainId, uint256 time)"),
  acked: parseAbiItem("event CommandAcked(bytes32 indexed commandId, uint256 indexed chainId)"),
};

export const STATE = ["none", "armed", "funding", "open", "paying", "closed", "failed"];
export const SPLIT_STATE = ["none", "declared", "preparing", "prepared", "committing", "resuming", "done", "aborting", "aborted", "rejected"];

/** Latest logs of an event, scanning backwards in chunks (public RPCs limit eth_getLogs ranges). */
export async function latestLogs(
  chainId: number,
  address: Address,
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  event: any,
  opts: { chunk?: number; maxChunks?: number; want?: number; args?: Record<string, unknown> } = {},
) {
  const c = client(chainId);
  // Lasna RPC: max range ~10,000 blocks (measured 2026-12-04); Base Sepolia public RPC: 200 blocks.
  const chunk = BigInt(opts.chunk ?? (chainId === LASNA ? 9999 : 199));
  const maxChunks = opts.maxChunks ?? (chainId === LASNA ? 30 : 30);
  const want = opts.want ?? 1;
  let to: bigint;
  try {
    to = await c.getBlockNumber();
  } catch (e) {
    console.error(`blockNumber ${chainId}:`, (e as Error).message.split(String.fromCharCode(10))[0]);
    return [];
  }
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const out: any[] = [];
  for (let i = 0; i < maxChunks && out.length < want; i++) {
    const from = to > chunk ? to - chunk + 1n : 0n;
    try {
      const logs = await c.getLogs({ address, event, args: opts.args, fromBlock: from, toBlock: to });
      out.unshift(...logs);
    } catch (e) {
      console.error(`getLogs ${chainId} ${from}-${to}:`, (e as Error).message.split(String.fromCharCode(10))[0]);
      break;
    }
    if (from === 0n) break;
    to = from - 1n;
  }
  return out.slice(-want);
}

/** Which chain a tx hash lives on (cached). */
const chainCache = new Map<string, number | null>();
let prebuilt: Record<string, number | null> | null = null;
function prebuiltChains(): Record<string, number | null> {
  if (prebuilt) return prebuilt;
  try {
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    const fs = require("node:fs") as typeof import("node:fs");
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    const path = require("node:path") as typeof import("node:path");
    prebuilt = JSON.parse(fs.readFileSync(path.join(process.cwd(), "src", "data", "tx-chains.json"), "utf8"));
  } catch {
    prebuilt = {};
  }
  return prebuilt!;
}
export async function resolveChain(hash: Hex): Promise<number | null> {
  const pre = prebuiltChains()[hash.toLowerCase()];
  if (pre !== undefined) return pre;
  if (chainCache.has(hash)) return chainCache.get(hash)!;
  for (const id of [LASNA, BASE, UNI]) {
    try {
      await client(id).getTransaction({ hash });
      chainCache.set(hash, id);
      return id;
    } catch {
      /* not on this chain */
    }
  }
  chainCache.set(hash, null);
  return null;
}

export const fmt = {
  kusd: (v: bigint | number | string) => (Number(BigInt(v)) / 1e6).toLocaleString("en-US", { maximumFractionDigits: 6 }),
  shares: (v: bigint | number | string) => (Number(BigInt(v)) / 1e18).toLocaleString("en-US", { maximumFractionDigits: 6 }),
  time: (t: bigint | number) => {
    const n = Number(t);
    if (!n) return "—";
    const d = new Date(n * 1000);
    return Number.isNaN(d.getTime()) ? String(t) : d.toISOString().replace("T", " ").slice(0, 19) + " UTC";
  },
};

/**
 * History located through the evidence run files: every recorded tx of a run that mentions `who` is fetched from
 * chain and its logs decoded; only events of the given kinds that name `who` are kept. (Public RPCs cannot scan
 * hours of Base blocks: eth_getLogs is limited to 200 blocks there.)
 */
export async function historyFromEvidence(
  who: Address,
  runs: { file: string; data: unknown; hashes: { hash: string }[] }[],
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  events: { name: string; event: any; field: string; address?: string }[],
) {
  const w = who.toLowerCase();
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const out: { kind: string; chainId: number; hash: string; logIndex: number; args: any; run: string }[] = [];
  const seen = new Set<string>();
  for (const r of runs) {
    if (!JSON.stringify(r.data).toLowerCase().includes(w)) continue;
    const fresh = r.hashes.map((x) => x.hash).filter((h) => !seen.has(h) && (seen.add(h), true));
    const chains = await Promise.all(fresh.map((h) => resolveChain(h as Hex)));
    const wanted = fresh.map((h, i) => [h, chains[i]] as const).filter(([, c]) => c && c !== LASNA) as [string, number][];
    const receipts: { hash: string; chainId: number; rc: Awaited<ReturnType<PublicClient["getTransactionReceipt"]>> | null }[] = [];
    for (let i = 0; i < wanted.length; i += 8) {
      const part = wanted.slice(i, i + 8);
      const got = await Promise.all(part.map(([h, c]) => client(c).getTransactionReceipt({ hash: h as Hex }).catch(() => null)));
      part.forEach(([h, c], k) => receipts.push({ hash: h, chainId: c, rc: got[k] }));
    }
    for (const { hash, chainId, rc } of receipts) {
      if (!rc) continue;
      for (const log of rc.logs) {
        for (const e of events) {
          if (e.address && log.address.toLowerCase() !== e.address.toLowerCase()) continue;
          // decodeEventLog with a single-event ABI does not check the signature: match topic0 explicitly
          if (log.topics[0]?.toLowerCase() !== toEventSelector(e.event).toLowerCase()) continue;
          try {
            // eslint-disable-next-line @typescript-eslint/no-explicit-any
            const dec = decodeEventLog({ abi: [e.event], data: log.data, topics: log.topics }) as any;
            // eslint-disable-next-line @typescript-eslint/no-explicit-any
            const a = dec.args as any;
            if (String(a[e.field]).toLowerCase() === w) out.push({ kind: e.name, chainId, hash, logIndex: log.logIndex, args: a, run: r.file });
          } catch {
            /* not this event */
          }
        }
      }
    }
  }
  return out;
}
