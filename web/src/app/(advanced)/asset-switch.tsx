"use client";

import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";

/** Switches every page between supported assets by the `asset` query parameter. */
export default function AssetSwitch({ symbols }: { symbols: string[] }) {
  const path = usePathname();
  const params = useSearchParams();
  const cur = params.get("asset") ?? symbols[0];
  if (symbols.length < 2) return null;
  return (
    <span className="flex flex-wrap items-center gap-1.5 md:ml-auto">
      <span className="mr-1 text-black/40">Stock</span>
      {symbols.map((s) => {
        const q = new URLSearchParams(params.toString());
        q.set("asset", s);
        const on = s.toLowerCase() === cur.toLowerCase();
        return (
          <Link
            key={s}
            href={`${path}?${q.toString()}`}
            className={`rounded-full px-3 py-1 ${on ? "bg-[#16181d] font-medium text-white" : "bg-[#f4f3ef] text-black/60 hover:text-black"}`}
          >
            {s}
          </Link>
        );
      })}
    </span>
  );
}

/** Top navigation that keeps the selected asset when moving between pages. */
export function NavLinks() {
  const path = usePathname();
  const params = useSearchParams();
  const a = params.get("asset");
  const q = a ? `?asset=${encodeURIComponent(a)}` : "";
  const items: [string, string][] = [["/ledger", "Ledger"], ["/holder", "Holder"], ["/issuer", "Issuer"], ["/rates", "Rate lock"], ["/evidence", "Evidence"], ["/demo", "Demo control"]];
  return (
    <nav className="flex flex-wrap gap-1">
      {items.map(([h, l]) => (
        <Link key={h} href={h + q} className={`rounded-full px-3 py-1 ${path === h ? "bg-black/5 font-medium text-black" : "text-black/55 hover:text-black"}`}>
          {l}
        </Link>
      ))}
    </nav>
  );
}
