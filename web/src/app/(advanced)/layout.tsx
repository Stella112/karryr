import { Suspense } from "react";
import { assets } from "@/lib/evidence";
import { Nav, Footer } from "../(site)/ui";
import AssetSwitch, { NavLinks } from "./asset-switch";

export default function AdvancedLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  const symbols = assets().map((a) => a.symbol);
  return (
    <div className="min-h-screen overflow-x-hidden bg-[#f4f3ef] text-[#16181d]">
      <Nav app />
      <div className="border-b border-black/5 bg-white/60">
        <div className="mx-auto flex max-w-6xl flex-wrap items-center gap-x-6 gap-y-3 px-6 py-3 text-sm">
          <span className="rounded-full bg-black/5 px-3 py-1 text-xs font-medium text-black/50">Advanced view · for checking the robot</span>
          <Suspense fallback={null}>
            <NavLinks />
          </Suspense>
          <Suspense fallback={null}>
            <AssetSwitch symbols={symbols} />
          </Suspense>
        </div>
      </div>
      <div className="adv">
        <main>{children}</main>
      </div>
      <Footer />
    </div>
  );
}
