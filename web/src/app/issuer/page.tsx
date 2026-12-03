import { parseAbi, type Address } from "viem";
import { BASE, LASNA, UNI, client } from "@/lib/chains";
import { current } from "@/lib/evidence";
import { CHAIN_NAME, short } from "@/lib/explorer";
import { SPLIT_STATE, STATE, fmt, payoutAbi, registerAbi } from "@/lib/reads";
import Declare from "./declare";

export const dynamic = "force-dynamic";

const issuerAbi = parseAbi(["function nextActionId() view returns (uint256)", "function owner() view returns (address)"]);

export default async function Issuer() {
  const d = current();
  if (!d) return <p>No deployment found.</p>;
  const reg = d.lasna.register as Address;
  const lc = client(LASNA);
  const [next, owner] = await Promise.all([
    client(BASE).readContract({ address: d.issuer.address, abi: issuerAbi, functionName: "nextActionId" }),
    client(BASE).readContract({ address: d.issuer.address, abi: issuerAbi, functionName: "owner" }),
  ]);
  const ids = Array.from({ length: Number(next) - 1 }, (_, i) => BigInt(i + 1)).reverse();
  const actions = await Promise.all(
    ids.map(async (id) => {
      const [dv, sp] = await Promise.all([
        lc.readContract({ address: reg, abi: registerAbi, functionName: "divs", args: [id] }),
        lc.readContract({ address: reg, abi: registerAbi, functionName: "splits", args: [id] }),
      ]);
      const isSplit = sp[0] !== 0;
      const cmds: { label: string; chain: number; cmd: `0x${string}` }[] = [];
      for (const c of [BASE, UNI]) {
        if (isSplit) {
          for (const [step, name] of [[1, "prepare"], [2, "commit"], [3, "resume"]] as const) {
            cmds.push({ label: name, chain: c, cmd: await lc.readContract({ address: reg, abi: registerAbi, functionName: "splitCommandId", args: [id, step, BigInt(c)] }) });
          }
        } else {
          cmds.push({ label: "fund", chain: c, cmd: await lc.readContract({ address: reg, abi: registerAbi, functionName: "fundCommandId", args: [id, BigInt(c)] }) });
          cmds.push({ label: "pay", chain: c, cmd: await lc.readContract({ address: reg, abi: registerAbi, functionName: "payCommandId", args: [id, BigInt(c)] }) });
        }
      }
      const acked = await Promise.all(cmds.map((x) => lc.readContract({ address: reg, abi: registerAbi, functionName: "acked", args: [x.cmd] })));
      let cap: { chain: number; ben: string; amount: bigint; paid: boolean }[] = [];
      if (!isSplit && dv[0] >= 3) {
        for (const [c, side] of [[BASE, d.baseSepolia], [UNI, d.unichainSepolia]] as const) {
          const bens = await client(c).readContract({ address: side.payout, abi: payoutAbi, functionName: "beneficiaries", args: [id] });
          const rows = await Promise.all(bens.map((b) => client(c).readContract({ address: side.payout, abi: payoutAbi, functionName: "claimOf", args: [id, b] })));
          cap = cap.concat(bens.map((b, k) => ({ chain: c, ben: b, amount: rows[k][1], paid: rows[k][2] })));
        }
      }
      return { id, dv, sp, isSplit, cmds, acked, cap };
    }),
  );
  return (
    <>
      <h1>Issuer view</h1>
      <p className="lead">
        Corporate actions declared on KarryrIssuer ({short(d.issuer.address)}, owner {short(owner)}), and how KarryrRegister on Lasna is
        running each one, read from chain now.
      </p>
      <Declare issuer={d.issuer.address} owner={owner} />
      {actions.length === 0 && <p className="small">No actions declared on this deployment yet.</p>}
      {actions.map((a) => (
        <section key={String(a.id)}>
          <h2>
            Action {String(a.id)} · {a.isSplit ? `split ${a.sp[2]}-for-${a.sp[3]}` : "dividend"} ·{" "}
            <span className="tag">{a.isSplit ? SPLIT_STATE[a.sp[0]] : STATE[a.dv[0]]}</span>
          </h2>
          {a.isSplit ? (
            <p className="small">effective {fmt.time(a.sp[4])}</p>
          ) : (
            <p className="small">
              record {fmt.time(a.dv[3])} · pay {fmt.time(a.dv[4])} · total {fmt.kusd(a.dv[5] < 0n ? 0n : a.dv[5])} = allocated {fmt.kusd(a.dv[6] < 0n ? 0n : a.dv[6])} + withheld{" "}
              {fmt.kusd(a.dv[7] < 0n ? 0n : a.dv[7])} + residual {fmt.kusd(a.dv[8] < 0n ? 0n : a.dv[8])} kUSD · paid {fmt.kusd(a.dv[9])}
            </p>
          )}
          <div className="scroll"><table>
            <thead><tr><th>Step</th><th>Chain</th><th>Command id</th><th>Ack</th></tr></thead>
            <tbody>
              {a.cmds.map((c, k) => (
                <tr key={c.cmd}>
                  <td>{c.label}</td>
                  <td>{CHAIN_NAME[c.chain]}</td>
                  <td className="mono">{short(c.cmd, 8)}</td>
                  <td className={a.acked[k] ? "ok" : "warn"}>{a.acked[k] ? "acked" : "pending"}</td>
                </tr>
              ))}
            </tbody>
          </table></div>
          {a.cap.length > 0 && (
            <>
              <p><a href={`/api/report?action=${a.id}`}>Download paid-versus-owed report (CSV)</a></p>
              <h2 style={{ fontSize: 15 }}>Cross-chain cap table at the cut (entitlements)</h2>
              <div className="scroll"><table>
                <thead><tr><th>Chain</th><th>Beneficiary</th><th className="num">owed kUSD</th><th>paid</th></tr></thead>
                <tbody>
                  {a.cap.map((r) => (
                    <tr key={r.chain + r.ben}>
                      <td>{CHAIN_NAME[r.chain]}</td>
                      <td className="mono">{r.ben}</td>
                      <td className="num">{fmt.kusd(r.amount)}</td>
                      <td className={r.paid ? "ok" : "warn"}>{r.paid ? "yes" : "no"}</td>
                    </tr>
                  ))}
                </tbody>
              </table></div>
            </>
          )}
        </section>
      ))}
    </>
  );
}
