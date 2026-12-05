import { parseAbi, type Address } from "viem";
import { BASE, LASNA, client } from "@/lib/chains";
import { index, load } from "@/lib/evidence";
import { addrUrl, short } from "@/lib/explorer";
import { fmt } from "@/lib/reads";
import RateActions from "./actions";

export const dynamic = "force-dynamic";

const swapAbi = parseAbi([
  "function swapCount() view returns (uint256)",
  "function swaps(uint256) view returns ((uint128 notional, uint32 fixedBps, uint32 period, uint16 periods, uint16 settled, uint8 status, uint64 start, uint128 maintenance, uint256 lastIndex, uint128[2] margin, uint16[2] calledAt))",
  "function ownerOf(uint256) view returns (address)",
]);
const aaveAbi = parseAbi(["function getReserveNormalizedVariableDebt(address) view returns (uint256)"]);
const agentAbi = parseAbi(["function obsCount() view returns (uint256)", "function liveCount() view returns (uint256)"]);
const STATUS = ["", "open (waiting for a taker)", "live", "closed at maturity", "unwound (margin not met)"];

export default async function Rates() {
  const f = index().deployments.find((x) => x === "deploy-phase9.json");
  if (!f) return <p>No rate-lock deployment in evidence/.</p>;
  const d = load(f);
  const swap = d.rateSwap.address as Address;
  const c = client(BASE);
  const [n, idx, obs, live] = await Promise.all([
    c.readContract({ address: swap, abi: swapAbi, functionName: "swapCount" }),
    c.readContract({ address: d.rateSwap.aavePool, abi: aaveAbi, functionName: "getReserveNormalizedVariableDebt", args: [d.rateSwap.usdc] }),
    client(LASNA).readContract({ address: d.rateAgent.address, abi: agentAbi, functionName: "obsCount" }).catch(() => 0n),
    client(LASNA).readContract({ address: d.rateAgent.address, abi: agentAbi, functionName: "liveCount" }).catch(() => 0n),
  ]);
  const ids = Array.from({ length: Number(n) }, (_, i) => BigInt(i)).reverse().slice(0, 20);
  const swaps = await Promise.all(
    ids.map(async (id) => {
      const s = await c.readContract({ address: swap, abi: swapAbi, functionName: "swaps", args: [id] });
      const [fx, fl] = await Promise.all([
        c.readContract({ address: swap, abi: swapAbi, functionName: "ownerOf", args: [2n * id] }).catch(() => "—"),
        c.readContract({ address: swap, abi: swapAbi, functionName: "ownerOf", args: [2n * id + 1n] }).catch(() => "—"),
      ]);
      return { id, s, fx, fl };
    }),
  );
  return (
    <>
      <h1>Fixed-rate lock</h1>
      <p className="lead">
        Interest-rate swaps on Aave v3 USDC variable debt (Base Sepolia). Each side is an NFT position; KarryrRateAgent on Lasna computes
        the Aave index from ReserveDataUpdated and settles every period, with margin calls, unwind and maturity.
      </p>
      <div className="grid">
        <div className="card"><div className="k">Aave USDC variable debt index (now)</div><div className="v mono" style={{ fontSize: 15 }}>{(Number(idx) / 1e27).toFixed(12)}</div></div>
        <div className="card"><div className="k">Agent index observations / live swaps</div><div className="v">{String(obs)} / {String(live)}</div></div>
        <div className="card"><div className="k">Contracts</div><div className="small mono">swap <a href={addrUrl(BASE, swap)} target="_blank">{short(swap)}</a><br />agent <a href={addrUrl(LASNA, d.rateAgent.address)} target="_blank">{short(d.rateAgent.address)}</a></div></div>
      </div>
      <h2>Positions</h2>
      <div className="scroll"><table>
        <thead><tr><th>Swap</th><th className="num">Notional</th><th className="num">Fixed</th><th>Period</th><th>Settled</th><th>Status</th><th className="num">Margin fixed / floating</th><th>Fixed payer (NFT {"2·id"})</th><th>Floating payer</th></tr></thead>
        <tbody>
          {swaps.map(({ id, s, fx, fl }) => (
            <tr key={String(id)}>
              <td>{String(id)}</td>
              <td className="num">{fmt.kusd(s.notional)}</td>
              <td className="num">{s.fixedBps / 100}%</td>
              <td>{s.period}s × {s.periods}</td>
              <td>{s.settled}/{s.periods}</td>
              <td>{STATUS[s.status]}{s.calledAt[0] || s.calledAt[1] ? <span className="warn"> · margin call</span> : null}</td>
              <td className="num">{fmt.kusd(s.margin[0])} / {fmt.kusd(s.margin[1])}</td>
              <td className="mono">{short(String(fx))}</td>
              <td className="mono">{short(String(fl))}</td>
            </tr>
          ))}
        </tbody>
      </table></div>
      <h2>Open or take a swap</h2>
      <RateActions swap={swap} kusd={d.rateSwap.kusd} />
    </>
  );
}
