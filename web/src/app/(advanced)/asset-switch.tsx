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
    <span className="flex items-center gap-2 text-sm">
      <span className="text-[color:var(--muted)]">asset</span>
      {symbols.map((s) => {
        const q = new URLSearchParams(params.toString());
        q.set("asset", s);
        const on = s.toLowerCase() === cur.toLowerCase();
        return (
          <Link
            key={s}
            href={`${path}?${q.toString()}`}
            className={`rounded-full border px-3 py-0.5 ${on ? "border-[color:var(--accent)] font-semibold" : "border-[color:var(--line)]"}`}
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
  const params = useSearchParams();
  const a = params.get("asset");
  const q = a ? `?asset=${encodeURIComponent(a)}` : "";
  const items: [string, string][] = [["/ledger", "Ledger"], ["/holder", "Holder"], ["/issuer", "Issuer"], ["/rates", "Rate lock"], ["/evidence", "Evidence"], ["/demo", "Demo control"]];
  return (
    <nav className="flex flex-wrap gap-4">
      {items.map(([h, l]) => (
        <Link key={h} href={h + q}>{l}</Link>
      ))}
    </nav>
  );
}
