import { isAddress, parseAbi, type Address } from "viem";
import { BASE, LASNA, UNI, client } from "@/lib/chains";
import { current, hashesOf, index, load } from "@/lib/evidence";
import { CHAIN_NAME, short, txUrl } from "@/lib/explorer";
import HolderActions from "./actions";
import { EV, SPLIT_STATE, STATE, erc20Abi, fmt, historyFromEvidence, latestLogs, ledgerAbi, lendingAbi, mandatesAbi, registerAbi, stockAbi } from "@/lib/reads";

export const dynamic = "force-dynamic";

const xferAbi = parseAbi([
  "function xfers(bytes32) view returns (uint256 srcChainId, uint256 dstChainId, address from, address recipient, uint256 amountRaw, uint256 burnTime, uint256 mintTime, bool burnSeen, bool mintSeen, bool requested)",
]);

export default async function Holder({ searchParams }: { searchParams: Promise<{ addr?: string; asset?: string }> }) {
  const { addr, asset } = await searchParams;
  const d = current(asset);
  const ok = !!addr && isAddress(addr);
  return (
    <>
      <h1>Holder view</h1>
      <p className="lead">Everything below is read from chain now, for any address. History: recent blocks scanned, plus every transaction recorded in the evidence run files that mention the address (fetched and decoded from chain).</p>
      <form className="inline" action="/holder">
        {asset && <input type="hidden" name="asset" value={asset} />}
        <input name="addr" placeholder="0x… holder address" defaultValue={addr ?? ""} />
        <button type="submit">Look up</button>
      </form>
      {addr && !ok && <p className="bad">Not an address.</p>}
      {d && (
        <details style={{ margin: "0 0 16px" }}>
          <summary>Act with your wallet: bridge, collateral, borrow, mandates, claims destination</summary>
          <HolderActions
            base={{ stock: d.baseSepolia.stock, bridge: d.baseSepolia.bridge, lending: d.baseSepolia.lending, payout: d.baseSepolia.payout }}
            uni={{ stock: d.unichainSepolia.stock, bridge: d.unichainSepolia.bridge, lending: d.unichainSepolia.lending, payout: d.unichainSepolia.payout }}
            mandates={d.mandates?.address}
            relay={d.crossChain?.relay}
            symbol={d.symbol ?? "kAAPL"}
          />
        </details>
      )}
      {ok && d && <HolderData d={d} who={addr as Address} />}
    </>
  );
}

// eslint-disable-next-line @typescript-eslint/no-explicit-any
async function upcomingActions(d: any) {
  const issuerAbi = parseAbi(["function nextActionId() view returns (uint256)"]);
  const next = await client(BASE).readContract({ address: d.issuer.address, abi: issuerAbi, functionName: "nextActionId" }).catch(() => 1n);
  const out: { id: number; kind: string; state: string; t1: bigint; t2: bigint }[] = [];
  for (let i = Number(next) - 1; i >= 1 && out.length < 8; i--) {
    const id = BigInt(i);
    const [dv, sp] = await Promise.all([
      client(LASNA).readContract({ address: d.lasna.register, abi: registerAbi, functionName: "divs", args: [id] }),
      client(LASNA).readContract({ address: d.lasna.register, abi: registerAbi, functionName: "splits", args: [id] }),
    ]);
    if (sp[0] !== 0 && sp[0] < 6) out.push({ id: i, kind: `split ${sp[2]}-for-${sp[3]}`, state: SPLIT_STATE[sp[0]], t1: sp[4], t2: 0n });
    else if (dv[0] >= 1 && dv[0] <= 4) out.push({ id: i, kind: "dividend", state: STATE[dv[0]], t1: dv[3], t2: dv[4] });
  }
  return out;
}

// eslint-disable-next-line @typescript-eslint/no-explicit-any
async function HolderData({ d, who }: { d: any; who: Address }) {
  const sym: string = d.symbol ?? "kAAPL";
  const sides = [
    { id: BASE, s: d.baseSepolia },
    { id: UNI, s: d.unichainSepolia },
  ];
  const rows = await Promise.all(
    sides.map(async ({ id, s }) => {
      const c = client(id);
      const [disp, raw, mult, kusd, coll, debt, val, liq] = await Promise.all([
        c.readContract({ address: s.stock, abi: stockAbi, functionName: "balanceOf", args: [who] }),
        c.readContract({ address: s.stock, abi: stockAbi, functionName: "rawBalanceOf", args: [who] }),
        c.readContract({ address: s.stock, abi: stockAbi, functionName: "multiplier" }),
        c.readContract({ address: s.kusd, abi: erc20Abi, functionName: "balanceOf", args: [who] }),
        c.readContract({ address: s.lending, abi: lendingAbi, functionName: "collateralRaw", args: [who] }),
        c.readContract({ address: s.lending, abi: lendingAbi, functionName: "debt", args: [who] }),
        c.readContract({ address: s.lending, abi: lendingAbi, functionName: "collateralValue", args: [who] }),
        c.readContract({ address: s.lending, abi: lendingAbi, functionName: "isLiquidatable", args: [who] }),
      ]);
      return { id, disp, raw, mult, kusd, coll, debt, val, liq };
    }),
  );
  const bc = client(BASE);
  const rights = d.rights ?? {};
  const [vest, vault, mand] = await Promise.all([
    rights.vesting ? bc.readContract({ address: rights.vesting, abi: ledgerAbi, functionName: "heldRaw", args: [who] }) : 0n,
    rights.vault ? bc.readContract({ address: rights.vault, abi: erc20Abi, functionName: "balanceOf", args: [who] }) : 0n,
    d.mandates?.address ? bc.readContract({ address: d.mandates.address, abi: mandatesAbi, functionName: "mandates", args: [who] }) : null,
  ]);
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const [paidB, paidU, mandEx, burnsB, burnsU]: any[][] = await Promise.all([
    latestLogs(BASE, d.baseSepolia.payout, EV.paid, { args: { beneficiary: who }, want: 10, maxChunks: 60 }),
    latestLogs(UNI, d.unichainSepolia.payout, EV.paid, { args: { beneficiary: who }, want: 10, chunk: 2000, maxChunks: 20 }),
    d.mandates?.address ? latestLogs(BASE, d.mandates.address, EV.mandate, { args: { holder: who }, want: 10, maxChunks: 60 }) : [],
    latestLogs(BASE, d.baseSepolia.bridge, EV.burn, { args: { from: who }, want: 10, maxChunks: 60 }),
    latestLogs(UNI, d.unichainSepolia.bridge, EV.burn, { args: { from: who }, want: 10, chunk: 2000, maxChunks: 20 }),
  ]);
  const runs = index().runs.map((f) => { const data = load(f); return { file: f, data, hashes: hashesOf(data) }; });
  const hist = await historyFromEvidence(who, runs, [
    { name: "paid", event: EV.paid, field: "beneficiary" },
    { name: "mandate", event: EV.mandate, field: "holder" },
    { name: "burn", event: EV.burn, field: "from" },
  ]);
  const key = (h: string, i: number) => `${h}:${i}`;
  const live = new Set([...burnsB, ...burnsU].map((l) => l.transactionHash as string));
  const have = new Set([...paidB, ...paidU, ...mandEx, ...burnsB, ...burnsU].map((l) => key(l.transactionHash, l.logIndex)));
  for (const h of hist) {
    if (have.has(key(h.hash, h.logIndex))) continue;
    const l = { transactionHash: h.hash, logIndex: h.logIndex, args: h.args, run: h.run };
    if (h.kind === "paid") (h.chainId === BASE ? paidB : paidU).push(l);
    else if (h.kind === "mandate") mandEx.push(l);
    else (h.chainId === BASE ? burnsB : burnsU).push(l);
  }
  const burns = [...burnsB.map((l) => ({ ...l, chain: BASE })), ...burnsU.map((l) => ({ ...l, chain: UNI }))];
  // the current Register only knows transfers made on the current deployment; older runs are labelled by run file
  const xs = await Promise.all(
    burns.map((l) =>
      live.has(l.transactionHash)
        ? client(LASNA).readContract({ address: d.lasna.register, abi: xferAbi, functionName: "xfers", args: [l.args.transferId] })
        : Promise.resolve(null),
    ),
  );
  // portfolio value: display shares (wallet + collateral, both chains) at the demo pool price + kUSD
  const poolAbi = parseAbi(["function price() view returns (uint256)"]);
  const prices = await Promise.all(
    [[BASE, d.sync?.pool], [UNI, d.sync?.poolUni]].map(([c, pool]) =>
      pool ? client(c as number).readContract({ address: pool as Address, abi: poolAbi, functionName: "price" }).catch(() => 0n) : Promise.resolve(0n),
    ),
  );
  const value = rows.reduce((acc, r, k) => {
    const sharesDisplay = r.disp + (r.coll * r.mult) / 10n ** 18n;
    return acc + (sharesDisplay * (prices[k] as bigint)) / 10n ** 18n + r.kusd - r.debt;
  }, 0n);
  const upcoming = await upcomingActions(d);
  return (
    <>
      <div className="grid">
        <div className="card"><div className="k">Portfolio value (net of debt)</div><div className="v">{fmt.kusd(value)} kUSD</div>
          <div className="small">{sym} at the demo pool price on each chain + kUSD − KARRYR loan debt</div></div>
      </div>
      <h2>Upcoming corporate actions</h2>
      {upcoming.length === 0 ? <p className="small">None pending on this deployment.</p> : (
        <div className="scroll"><table>
          <thead><tr><th>Action</th><th>Kind</th><th>State</th><th>Record / effective</th><th>Pay</th></tr></thead>
          <tbody>{upcoming.map((u) => (
            <tr key={u.id}><td>{u.id}</td><td>{u.kind}</td><td><span className="tag">{u.state}</span></td><td>{fmt.time(u.t1)}</td><td>{u.t2 ? fmt.time(u.t2) : "—"}</td></tr>
          ))}</tbody>
        </table></div>
      )}
      <h2>Balances</h2>
      <div className="scroll">
        <table>
          <thead>
            <tr><th>Chain</th><th className="num">{sym} (display)</th><th className="num">raw</th><th className="num">multiplier</th><th className="num">kUSD</th>
              <th className="num">collateral (raw)</th><th className="num">debt kUSD</th><th className="num">collateral value</th><th>liquidatable</th></tr>
          </thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.id}>
                <td>{CHAIN_NAME[r.id]}</td>
                <td className="num">{fmt.shares(r.disp)}</td>
                <td className="num">{fmt.shares(r.raw)}</td>
                <td className="num">×{Number(r.mult) / 1e18}</td>
                <td className="num">{fmt.kusd(r.kusd)}</td>
                <td className="num">{fmt.shares(r.coll)}</td>
                <td className="num">{fmt.kusd(r.debt)}</td>
                <td className="num">{fmt.kusd(r.val)}</td>
                <td className={r.liq ? "bad" : "ok"}>{String(r.liq)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <h2>Rights adapters and mandate (Base)</h2>
      <div className="grid">
        <div className="card"><div className="k">Held for you in vesting (raw)</div><div className="v">{fmt.shares(vest as bigint)}</div></div>
        <div className="card"><div className="k">Vault shares (v{sym})</div><div className="v">{fmt.shares(vault as bigint)}</div></div>
        <div className="card">
          <div className="k">Mandate</div>
          <div className="v" style={{ fontSize: 15 }}>
            {mand && mand[4]
              ? `repay ${mand[0] / 100}% · reinvest ${mand[1] / 100}% · savings ${mand[2] / 100}%${mand[2] ? ` → ${short(mand[3])}` : ""}`
              : "none"}
          </div>
        </div>
      </div>
      <p className="small">Claim links are keyed by gift, not by holder: see the gift&apos;s held address in the Evidence tab (Phase 7 run).</p>

      <h2>Bridge transfers (recent)</h2>
      {burns.length === 0 ? <p className="small">None found in the scanned range.</p> : (
        <div className="scroll"><table>
          <thead><tr><th>From</th><th>To chain</th><th className="num">amount (raw)</th><th>status (Register)</th><th>burn tx</th></tr></thead>
          <tbody>
            {burns.map((l, k) => (
              <tr key={l.transactionHash}>
                <td>{CHAIN_NAME[l.chain]}</td>
                <td>{CHAIN_NAME[Number(l.args.dstChainId)]}</td>
                <td className="num">{fmt.shares(l.args.amountRaw)}</td>
                <td>{xs[k] ? (xs[k]![8] ? <span className="ok">minted</span> : <span className="warn">in transit</span>) : <span className="small">earlier deployment ({(l as { run?: string }).run})</span>}</td>
                <td className="mono"><a href={txUrl(l.chain, l.transactionHash)} target="_blank">{short(l.transactionHash)}</a></td>
              </tr>
            ))}
          </tbody>
        </table></div>
      )}

      <h2>Dividend history</h2>
      {paidB.length + paidU.length === 0 ? <p className="small">No payments found in the scanned range.</p> : (
        <div className="scroll"><table>
          <thead><tr><th>Chain</th><th>Action</th><th className="num">kUSD</th><th>Paid at</th><th>tx</th></tr></thead>
          <tbody>
            {[...paidB.map((l) => ({ ...l, chain: BASE })), ...paidU.map((l) => ({ ...l, chain: UNI }))].map((l) => (
              <tr key={l.transactionHash + l.logIndex}>
                <td>{CHAIN_NAME[l.chain]}</td>
                <td>{String(l.args.actionId)}</td>
                <td className="num">{fmt.kusd(l.args.amount)}</td>
                <td>{fmt.time(l.args.time)}</td>
                <td className="mono"><a href={txUrl(l.chain, l.transactionHash)} target="_blank">{short(l.transactionHash)}</a></td>
              </tr>
            ))}
          </tbody>
        </table></div>
      )}
      <h2>Mandate executions</h2>
      {mandEx.length === 0 ? <p className="small">None found in the scanned range.</p> : (
        <div className="scroll"><table>
          <thead><tr><th>Action</th><th className="num">amount</th><th className="num">repaid (Aave)</th><th className="num">reinvested</th><th className="num">saved</th><th className="num">residual</th><th>tx</th></tr></thead>
          <tbody>
            {mandEx.map((l) => (
              <tr key={l.transactionHash}>
                <td>{String(l.args.actionId)}</td>
                <td className="num">{fmt.kusd(l.args.amount)}</td>
                <td className="num">{fmt.kusd(l.args.repaid)}</td>
                <td className="num">{fmt.kusd(l.args.reinvested)}</td>
                <td className="num">{fmt.kusd(l.args.saved)}</td>
                <td className="num">{fmt.kusd(l.args.residual)}</td>
                <td className="mono"><a href={txUrl(BASE, l.transactionHash)} target="_blank">{short(l.transactionHash)}</a></td>
              </tr>
            ))}
          </tbody>
        </table></div>
      )}
    </>
  );
}
