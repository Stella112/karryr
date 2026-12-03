import Link from "next/link";
import { type Hex } from "viem";
import { hashesOf, index, load, raw } from "@/lib/evidence";
import { CHAIN_NAME, short, txUrl } from "@/lib/explorer";
import { resolveChain } from "@/lib/reads";

export const dynamic = "force-dynamic";

export default async function Evidence({ searchParams }: { searchParams: Promise<{ run?: string }> }) {
  const { run } = await searchParams;
  const idx = index();
  const files = [...idx.runs, ...idx.deployments, ...idx.reports];
  const sel = run && files.includes(run) ? run : null;
  return (
    <>
      <h1>Evidence</h1>
      <p className="lead">Run files written by the scenario scripts (evidence/). Pick one to see every transaction it recorded, each resolved to its chain and linked.</p>
      <div className="grid">
        {[["Scenario runs", idx.runs], ["Deployments", idx.deployments], ["Reports (CSV)", idx.reports]].map(([title, list]) => (
          <div className="card" key={title as string}>
            <div className="k">{title as string}</div>
            <ul style={{ margin: "6px 0 0", paddingLeft: 18 }}>
              {(list as string[]).map((f) => (
                <li key={f}><Link href={`/evidence?run=${encodeURIComponent(f)}`}>{f}</Link></li>
              ))}
            </ul>
          </div>
        ))}
      </div>
      {sel && (sel.endsWith(".csv") ? <Csv file={sel} /> : <Run file={sel} />)}
    </>
  );
}

async function Run({ file }: { file: string }) {
  const data = load(file);
  const hs = hashesOf(data);
  const chains = await Promise.all(hs.map((h) => resolveChain(h.hash as Hex)));
  return (
    <>
      <h2>{file}: {hs.length} transactions</h2>
      <div className="scroll"><table>
        <thead><tr><th>Field</th><th>Chain</th><th>Tx</th></tr></thead>
        <tbody>
          {hs.map((h, k) => (
            <tr key={h.label + h.hash}>
              <td className="mono">{h.label}</td>
              <td>{chains[k] ? CHAIN_NAME[chains[k]!] : /command|transferid|codehash|cmd/i.test(h.label) ? <span className="small">id (not a tx)</span> : <span className="warn">not found</span>}</td>
              <td className="mono">{chains[k] ? <a href={txUrl(chains[k]!, h.hash)} target="_blank">{short(h.hash, 10)}</a> : short(h.hash, 10)}</td>
            </tr>
          ))}
        </tbody>
      </table></div>
      <details style={{ marginTop: 12 }}>
        <summary>Raw run file</summary>
        <pre className="mono" style={{ whiteSpace: "pre-wrap", wordBreak: "break-all" }}>{JSON.stringify(data, null, 1)}</pre>
      </details>
    </>
  );
}

function Csv({ file }: { file: string }) {
  const rows = raw(file).trim().split(/\r?\n/).map((l) => l.split(","));
  return (
    <>
      <h2>{file}</h2>
      <div className="scroll"><table>
        <thead><tr>{rows[0].map((h) => <th key={h}>{h}</th>)}</tr></thead>
        <tbody>{rows.slice(1).map((r, i) => <tr key={i}>{r.map((c, j) => <td key={j} className="mono">{c}</td>)}</tr>)}</tbody>
      </table></div>
    </>
  );
}
