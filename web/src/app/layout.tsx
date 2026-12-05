import type { Metadata } from "next";
import { Suspense } from "react";
import { assets } from "@/lib/evidence";
import AssetSwitch, { NavLinks } from "./asset-switch";
import "./globals.css";

export const metadata: Metadata = {
  title: "KARRYR",
  description: "On-chain transfer agent for tokenized stocks across Base Sepolia and Unichain Sepolia, run by Reactive Lasna.",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  const symbols = assets().map((a) => a.symbol);
  return (
    <html lang="en">
      <body>
        <header className="top flex flex-wrap items-baseline gap-5 border-b px-6 py-3">
          <span className="brand font-bold tracking-wide">KARRYR</span>
          <Suspense fallback={null}>
            <NavLinks />
          </Suspense>
          <Suspense fallback={null}>
            <AssetSwitch symbols={symbols} />
          </Suspense>
          <span className="small ml-auto">testnets: Base Sepolia · Unichain Sepolia · Reactive Lasna</span>
        </header>
        <main>{children}</main>
      </body>
    </html>
  );
}
