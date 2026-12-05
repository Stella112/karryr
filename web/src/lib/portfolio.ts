import "server-only";
import { parseAbi, type Address } from "viem";
import { BASE, LASNA, UNI, client } from "@/lib/chains";
import { EV, SPLIT_STATE, STATE, erc20Abi, latestLogs, lendingAbi, mandatesAbi, payoutAbi, registerAbi, stockAbi } from "@/lib/reads";

const SYS = "0x8888888888888888888888888888888888888888" as const;
const sysAbi = parseAbi(["function debt(address) view returns (uint256)", "function reserves(address) view returns (uint256)"]);
const poolAbi = parseAbi(["function price() view returns (uint256)"]);
const issuerAbi = parseAbi(["function nextActionId() view returns (uint256)"]);
const gateAbi = parseAbi(["function frozen() view returns (bool)", "function frozenAt() view returns (uint256)"]);

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Deployment = any;

/** Health of the robot for one asset: books balance and the Reactive contracts are funded. */
export async function health(d: Deployment) {
  const lc = client(LASNA);
  const [holds, total, rd, wd, rr, mult] = await Promise.all([
    lc.readContract({ address: d.lasna.register, abi: registerAbi, functionName: "invariantHolds" }).catch(() => false),
    lc.readContract({ address: d.lasna.register, abi: registerAbi, functionName: "totalIssued" }).catch(() => 0n),
    lc.readContract({ address: SYS, abi: sysAbi, functionName: "debt", args: [d.lasna.register] }).catch(() => -1n),
    lc.readContract({ address: SYS, abi: sysAbi, functionName: "debt", args: [d.lasna.watchdog] }).catch(() => -1n),
    lc.readContract({ address: SYS, abi: sysAbi, functionName: "reserves", args: [d.lasna.register] }).catch(() => 0n),
    lc.readContract({ address: d.lasna.register, abi: registerAbi, functionName: "multiplier" }).catch(() => 10n ** 18n),
  ]);
  // KARRYR Guard (only stacks deployed with it): is either chain's payout frozen after a drain alarm?
  let guard: null | { frozenBase: boolean; frozenUni: boolean; funded: boolean } = null;
  if (d.guard?.gateBase) {
    const [fa, fb, gd] = await Promise.all([
      client(BASE).readContract({ address: d.guard.gateBase, abi: gateAbi, functionName: "frozen" }).catch(() => false),
      client(UNI).readContract({ address: d.guard.gateUni, abi: gateAbi, functionName: "frozen" }).catch(() => false),
      lc.readContract({ address: SYS, abi: sysAbi, functionName: "debt", args: [d.guard.guard] }).catch(() => -1n),
    ]);
    guard = { frozenBase: fa as boolean, frozenUni: fb as boolean, funded: gd === 0n };
  }
  return { booksBalance: holds as boolean, totalIssued: total as bigint, funded: rd === 0n && wd === 0n, fuel: rr as bigint, mult: mult as bigint, guard };
}

/** Recent and upcoming corporate actions, in plain words. */
export async function actions(d: Deployment) {
  const next = await client(BASE).readContract({ address: d.issuer.address, abi: issuerAbi, functionName: "nextActionId" }).catch(() => 1n);
  const out: { id: number; kind: "dividend" | "split"; title: string; status: string; done: boolean; when: bigint; paid?: bigint; total?: bigint }[] = [];
  for (let i = Number(next) - 1; i >= 1 && out.length < 6; i--) {
    const id = BigInt(i);
    const [dv, sp] = await Promise.all([
      client(LASNA).readContract({ address: d.lasna.register, abi: registerAbi, functionName: "divs", args: [id] }),
      client(LASNA).readContract({ address: d.lasna.register, abi: registerAbi, functionName: "splits", args: [id] }),
    ]);
    if (sp[0] !== 0) {
      const done = sp[0] === 6;
      out.push({ id: i, kind: "split", title: `${sp[2]}-for-${sp[3]} stock split`, status: done ? "Completed" : SPLIT_STATE[sp[0]] ?? "In progress", done, when: sp[4] });
    } else if (dv[0] !== 0) {
      const done = dv[0] === 5;
      out.push({ id: i, kind: "dividend", title: "Dividend", status: done ? "Paid to everyone" : STATE[dv[0]] ?? "In progress", done, when: dv[4], paid: dv[9], total: BigInt(dv[6]) });
    }
  }
  return out;
}

/** One person's position, read live from both chains. */
export async function portfolio(d: Deployment, who: Address) {
  const sides = [
    { id: BASE, name: "Base", s: d.baseSepolia, pool: d.sync?.pool },
    { id: UNI, name: "Unichain", s: d.unichainSepolia, pool: d.sync?.poolUni },
  ];
  const chains = await Promise.all(
    sides.map(async ({ id, name, s, pool }) => {
      const c = client(id);
      const [shares, raw, mult, cash, coll, debt, price] = await Promise.all([
        c.readContract({ address: s.stock, abi: stockAbi, functionName: "balanceOf", args: [who] }),
        c.readContract({ address: s.stock, abi: stockAbi, functionName: "rawBalanceOf", args: [who] }),
        c.readContract({ address: s.stock, abi: stockAbi, functionName: "multiplier" }),
        c.readContract({ address: s.kusd, abi: erc20Abi, functionName: "balanceOf", args: [who] }),
        c.readContract({ address: s.lending, abi: lendingAbi, functionName: "collateralRaw", args: [who] }),
        c.readContract({ address: s.lending, abi: lendingAbi, functionName: "debt", args: [who] }),
        pool ? c.readContract({ address: pool as Address, abi: poolAbi, functionName: "price" }).catch(() => 0n) : Promise.resolve(0n),
      ]);
      const pledged = ((coll as bigint) * (mult as bigint)) / 10n ** 18n;
      return { id, name, shares: shares as bigint, raw: raw as bigint, mult: mult as bigint, cash: cash as bigint, pledged, debt: debt as bigint, price: price as bigint };
    }),
  );
  // Payments: read each dividend's payment record directly (no log-range limits), then attach the tx if a recent log has it.
  const next = await client(BASE).readContract({ address: d.issuer.address, abi: issuerAbi, functionName: "nextActionId" }).catch(() => 1n);
  const ids = Array.from({ length: Math.max(0, Number(next) - 1) }, (_, i) => BigInt(i + 1));
  const claims = await Promise.all(
    ids.flatMap((id) =>
      sides.map(async ({ id: cid, name, s }) => {
        const r = await client(cid).readContract({ address: s.payout, abi: payoutAbi, functionName: "claimOf", args: [id, who] }).catch(() => null);
        return r && r[2] && r[1] > 0n ? { chain: name, chainId: cid, action: Number(id), amount: r[1] as bigint } : null;
      }),
    ),
  );
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const [paidB, paidU]: any[][] = await Promise.all([
    latestLogs(BASE, d.baseSepolia.payout, EV.paid, { args: { beneficiary: who }, want: 10, maxChunks: 40 }),
    latestLogs(UNI, d.unichainSepolia.payout, EV.paid, { args: { beneficiary: who }, want: 10, chunk: 2000, maxChunks: 20 }),
  ]);
  const logs = [...paidB.map((l) => ({ c: BASE, l })), ...paidU.map((l) => ({ c: UNI, l }))];
  const payments = claims
    .filter((x): x is NonNullable<typeof x> => !!x)
    .map((x) => {
      const hit = logs.find((g) => g.c === x.chainId && Number(g.l.args.actionId) === x.action);
      return { ...x, time: (hit?.l.args.time as bigint) ?? 0n, tx: (hit?.l.transactionHash as string) ?? "" };
    });
  payments.sort((a, b) => b.action - a.action);
  const mand = d.mandates?.address
    ? await client(BASE).readContract({ address: d.mandates.address, abi: mandatesAbi, functionName: "mandates", args: [who] }).catch(() => null)
    : null;
  const totalShares = chains.reduce((a, c) => a + c.shares + c.pledged, 0n);
  const value = chains.reduce((a, c) => a + ((c.shares + c.pledged) * c.price) / 10n ** 18n + c.cash - c.debt, 0n);
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const m = mand as any;
  const autoRepay = m && m[4] ? Number(m[0]) : 0;
  return { chains, payments, totalShares, value, autoRepay, received: payments.reduce((a, p) => a + p.amount, 0n) };
}
