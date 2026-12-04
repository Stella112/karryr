import type { Metadata } from "next";
import Link from "next/link";
import "./globals.css";

export const metadata: Metadata = {
  title: "KARRYR",
  description: "On-chain transfer agent for tokenized stocks across Base Sepolia and Unichain Sepolia, run by Reactive Lasna.",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body>
        <header className="top">
          <span className="brand">KARRYR</span>
          <nav>
            <Link href="/">Ledger</Link>
            <Link href="/holder">Holder</Link>
            <Link href="/issuer">Issuer</Link>
            <Link href="/rates">Rate lock</Link>
            <Link href="/evidence">Evidence</Link>
            <Link href="/demo">Demo control</Link>
          </nav>
          <span className="small">testnets: Base Sepolia · Unichain Sepolia · Reactive Lasna</span>
        </header>
        <main>{children}</main>
      </body>
    </html>
  );
}
