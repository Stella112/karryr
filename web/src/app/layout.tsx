import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "KARRYR — your shares, paid wherever they are",
  description:
    "KARRYR keeps the shareholder register for tokenized stocks across Base and Unichain, run automatically by Reactive Network.",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
