import Link from "next/link";
import { Suspense } from "react";
import { assets } from "@/lib/evidence";
import AssetSwitch, { NavLinks } from "./asset-switch";

export default function AdvancedLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  const symbols = assets().map((a) => a.symbol);
  return (
    <div className="adv">
      <header className="top flex flex-wrap items-baseline gap-5 border-b px-6 py-3">
        <Link href="/" className="brand font-bold tracking-wide">KARRYR</Link>
        <span className="tag">Advanced</span>
        <Suspense fallback={null}>
          <NavLinks />
        </Suspense>
        <Suspense fallback={null}>
          <AssetSwitch symbols={symbols} />
        </Suspense>
        <Link href="/app" className="ml-auto">← Back to my dashboard</Link>
      </header>
      <main>{children}</main>
    </div>
  );
}
