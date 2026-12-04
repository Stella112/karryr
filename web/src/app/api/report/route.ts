import { type Address } from "viem";
import { BASE, UNI, client } from "@/lib/chains";
import { current } from "@/lib/evidence";
import { payoutAbi, registerAbi } from "@/lib/reads";
import { LASNA } from "@/lib/chains";
import { parseAbi } from "viem";

export const dynamic = "force-dynamic";

const stockAbi = parseAbi(["function rawBalanceAt(address,uint256) view returns (uint256)", "function rawTotalSupplyAt(uint256) view returns (uint256)"]);

/** Issuer report for one dividend: cross-chain cap table at the record date + paid vs owed, as CSV (read from chain). */
export async function GET(req: Request) {
  const sp = new URL(req.url).searchParams;
  const id = BigInt(sp.get("action") ?? "0");
  const d = current(sp.get("asset") ?? undefined);
  if (!d || id === 0n) return new Response("missing ?action=", { status: 400 });
  const dv = await client(LASNA).readContract({ address: d.lasna.register as Address, abi: registerAbi, functionName: "divs", args: [id] });
  const rt = dv[3];
  const rows: string[] = ["chain,beneficiary,raw_in_wallet_at_record_time,owed_kusd_base_units,paid,outstanding"];
  let owed = 0n;
  let paid = 0n;
  for (const [c, side, name] of [[BASE, d.baseSepolia, "Base Sepolia"], [UNI, d.unichainSepolia, "Unichain Sepolia"]] as const) {
    const bens = await client(c).readContract({ address: side.payout, abi: payoutAbi, functionName: "beneficiaries", args: [id] });
    for (const b of bens) {
      const [, amount, isPaid] = await client(c).readContract({ address: side.payout, abi: payoutAbi, functionName: "claimOf", args: [id, b] });
      const raw = await client(c).readContract({ address: side.stock, abi: stockAbi, functionName: "rawBalanceAt", args: [b, rt] });
      owed += amount;
      if (isPaid) paid += amount;
      rows.push(`${name},${b},${raw},${amount},${isPaid ? "yes" : "no"},${isPaid ? 0n : amount}`);
    }
    const supply = await client(c).readContract({ address: side.stock, abi: stockAbi, functionName: "rawTotalSupplyAt", args: [rt] });
    rows.push(`${name},(record-time supply),${supply},,,`);
  }
  rows.push(`TOTAL,,,${owed},,${owed - paid}`);
  rows.push(`REGISTER,allocated,,${dv[6]},,`);
  return new Response(rows.join("\n") + "\n", {
    headers: { "content-type": "text/csv", "content-disposition": `attachment; filename="karryr-action-${id}-report.csv"` },
  });
}
