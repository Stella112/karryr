import { type Address } from "viem";
import { BASE, LASNA, UNI, client } from "@/lib/chains";
import { current } from "@/lib/evidence";
import { CHAIN_NAME, addrUrl, short, txUrl } from "@/lib/explorer";
import { EV, fmt, latestLogs, registerAbi } from "@/lib/reads";

export const dynamic = "force-dynamic";

export default async function Ledger({ searchParams }: { searchParams: Promise<{ asset?: string }> }) {
  const { asset } = await searchParams;
  const d = current(asset);
  if (!d) return <p>No deployment found in evidence/.</p>;
  const reg = d.lasna.register as Address;
  const lc = client(LASNA);
  const [sBase, sUni, inT, total, mult, holds, inv, bal] = await Promise.all([
    lc.readContract({ address: reg, abi: registerAbi, functionName: "supply", args: [BigInt(BASE)] }),
    lc.readContract({ address: reg, abi: registerAbi, functionName: "supply", args: [BigInt(UNI)] }),
    lc.readContract({ address: reg, abi: registerAbi, functionName: "inTransit" }),
    lc.readContract({ address: reg, abi: registerAbi, functionName: "totalIssued" }),
    lc.readContract({ address: reg, abi: registerAbi, functionName: "multiplier" }),
    lc.readContract({ address: reg, abi: registerAbi, functionName: "invariantHolds" }),
    latestLogs(LASNA, reg, EV.invariant),
    latestLogs(LASNA, reg, EV.balance),
  ]);
  const i = inv[0];
  const b = bal[0];
  const contracts: [string, number, string][] = [
    ["KarryrRegister", LASNA, d.lasna.register],
    ["KarryrWatchdog", LASNA, d.lasna.watchdog],
    ["KarryrIssuer", BASE, d.issuer.address],
    ...(["control", "stock", "bridge", "kusd", "payout", "lending"] as const).flatMap((k) => [
      [`${k} (Base)`, BASE, d.baseSepolia[k]] as [string, number, string],
      [`${k} (Unichain)`, UNI, d.unichainSepolia[k]] as [string, number, string],
    ]),
  ];
  return (
    <>
      <h1>Live ledger</h1>
      <p className="lead">
        Read now from KarryrRegister on Lasna ({d.file}). KARRYR Proof: supply on each chain plus tokens in transit must
        equal total issued; every dividend must balance.
      </p>
      <div className="grid">
        <div className="card"><div className="k">Supply Base (raw)</div><div className="v">{fmt.shares(sBase)}</div></div>
        <div className="card"><div className="k">Supply Unichain (raw)</div><div className="v">{fmt.shares(sUni)}</div></div>
        <div className="card"><div className="k">In transit</div><div className="v">{fmt.shares(inT)}</div></div>
        <div className="card"><div className="k">Total issued</div><div className="v">{fmt.shares(total)}</div></div>
      </div>
      <p className="eq">
        {fmt.shares(sBase)} + {fmt.shares(sUni)} + {fmt.shares(inT)} = {fmt.shares(sBase + sUni + inT)}{" "}
        {sBase + sUni + inT === total ? <span className="ok">= total issued ✓</span> : <span className="bad">≠ total issued {fmt.shares(total)}</span>}
        {"  "}· invariantHolds() = <b className={holds ? "ok" : "bad"}>{String(holds)}</b> · multiplier ×{Number(mult) / 1e18}
      </p>

      <h2>Latest Invariant event</h2>
      {i ? (
        <p className="eq">
          action {String(i.args.actionId)}: {fmt.shares(i.args.supplyBase)} + {fmt.shares(i.args.supplyUni)} + {fmt.shares(i.args.inTransit)} ={" "}
          {fmt.shares(i.args.total)} · holds <b className={i.args.holds ? "ok" : "bad"}>{String(i.args.holds)}</b> ·{" "}
          <a href={txUrl(LASNA, i.transactionHash)} target="_blank">{short(i.transactionHash)}</a>
        </p>
      ) : (
        <p className="small">No Invariant event in the scanned range.</p>
      )}
      <h2>Latest DividendBalance event</h2>
      {b ? (
        <p className="eq">
          action {String(b.args.actionId)}: total {fmt.kusd(b.args.total)} = allocated {fmt.kusd(b.args.allocated)} + withheld{" "}
          {fmt.kusd(b.args.withheld)} + residual {fmt.kusd(b.args.residual)} kUSD{" "}
          {b.args.total === b.args.allocated + b.args.withheld + b.args.residual ? <span className="ok">✓</span> : <span className="bad">✗</span>} ·{" "}
          <a href={txUrl(LASNA, b.transactionHash)} target="_blank">{short(b.transactionHash)}</a>
        </p>
      ) : (
        <p className="small">No DividendBalance event in the scanned range.</p>
      )}

      <h2>Deployed contracts</h2>
      <div className="scroll">
        <table>
          <thead><tr><th>Contract</th><th>Chain</th><th>Address</th></tr></thead>
          <tbody>
            {contracts.map(([n, c, a]) => (
              <tr key={n + a}>
                <td>{n}</td>
                <td>{CHAIN_NAME[c]}</td>
                <td className="mono"><a href={addrUrl(c, a)} target="_blank">{a}</a></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  );
}
