import Link from "next/link";
import { isAddress, type Address } from "viem";
import { assets, current } from "@/lib/evidence";
import { txUrl } from "@/lib/explorer";
import { actions, health, portfolio } from "@/lib/portfolio";
import { Nav, Footer } from "../ui";
import { AddressBar, ActionCards } from "./client";

export const dynamic = "force-dynamic";

const n = (v: bigint, dec = 18) => (Number(v) / 10 ** dec).toLocaleString("en-US", { maximumFractionDigits: 2 });
const date = (t: bigint) => (t > 0n ? new Date(Number(t) * 1000).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }) : "—");

export default async function Dashboard({ searchParams }: { searchParams: Promise<{ addr?: string; asset?: string }> }) {
  const { addr, asset } = await searchParams;
  const list = assets().map((a) => a.symbol);
  const sym = asset && list.includes(asset) ? asset : list.includes("kAMZN") ? "kAMZN" : list[0];
  const d = current(sym);
  const who = addr && isAddress(addr) ? (addr as Address) : null;
  const [h, acts, p] = d ? await Promise.all([health(d), actions(d), who ? portfolio(d, who) : Promise.resolve(null)]) : [null, [], null];

  return (
    <div className="min-h-screen overflow-x-hidden bg-[#f4f3ef] text-[#16181d]">
      <Nav app />
      <main className="mx-auto max-w-6xl px-6 pb-20 pt-10">
        <AddressBar assets={list} asset={sym} addr={addr ?? ""} />
        {addr && !who && <p className="mt-3 text-sm text-rose-600">That doesn’t look like a wallet address (it should start with 0x and be 42 characters).</p>}

        {/* health strip */}
        <div className="mt-6 flex flex-wrap gap-2 text-sm">
          <Pill ok={!!h?.booksBalance} yes="Books balance on both chains" no="Books don’t balance" />
          <Pill ok={!!h?.funded} yes="Robot running (fuelled)" no="Robot low on fuel — events may be missed" />
          {h?.guard &&
            (h.guard.frozenBase || h.guard.frozenUni ? (
              <Pill ok={false} yes="" no="Payouts frozen by the drain guard — the company is reviewing" />
            ) : (
              <Pill ok={h.guard.funded} yes="Drain guard on (watching both chains)" no="Drain guard low on fuel" />
            ))}
          <span className="rounded-full border border-black/10 bg-white px-3 py-1 text-black/50">Stock: {sym} · test network</span>
        </div>

        {!who ? (
          <Empty />
        ) : (
          p && (
            <>
              {/* summary */}
              <section className="mt-8 grid gap-4 md:grid-cols-3">
                <Big k="You own" v={`${n(p.totalShares)} ${sym}`} sub="across both chains, including shares pledged on a loan" />
                <Big k="Dividends received" v={`${n(p.received, 6)} kUSD`} sub={p.payments.length ? `${p.payments.length} payment${p.payments.length > 1 ? "s" : ""}` : "none yet"} />
                <Big k="Estimated value" v={`${n(p.value, 6)} kUSD`} sub="at the test market price, minus any loan" />
              </section>

              {/* where */}
              <section className="mt-8">
                <H t="Where your shares are" s="The same stock lives on two blockchains. KARRYR counts both." />
                <div className="grid gap-4 md:grid-cols-2">
                  {p.chains.map((c) => (
                    <div key={c.id} className="rounded-3xl border border-black/5 bg-white p-6">
                      <div className="flex items-center justify-between">
                        <p className="font-semibold">{c.name}</p>
                        <span className="text-xs text-black/40">{c.name === "Base" ? "Base Sepolia" : "Unichain Sepolia"}</span>
                      </div>
                      <p className="mt-3 text-3xl font-semibold tracking-tight">{n(c.shares)} <span className="text-base font-normal text-black/40">{sym}</span></p>
                      <div className="mt-4 grid grid-cols-3 gap-2 text-sm">
                        <Mini k="Cash (kUSD)" v={n(c.cash, 6)} />
                        <Mini k="Pledged on loan" v={n(c.pledged)} />
                        <Mini k="Loan owed" v={n(c.debt, 6)} />
                      </div>
                    </div>
                  ))}
                </div>
              </section>

              {/* payments */}
              <section className="mt-8">
                <H t="Money you received" s="Every dividend paid to this wallet, on either chain." />
                {p.payments.length === 0 ? (
                  <p className="rounded-3xl border border-dashed border-black/10 bg-white/60 p-6 text-black/50">No dividends paid to this wallet yet.</p>
                ) : (
                  <div className="overflow-hidden rounded-3xl border border-black/5 bg-white">
                    {p.payments.map((x) => (
                      <a key={x.chain + x.action} href={x.tx ? txUrl(x.chainId, x.tx) : `/evidence`} target={x.tx ? "_blank" : undefined} className="flex items-center justify-between border-b border-black/5 px-6 py-4 last:border-0 hover:bg-black/[0.02]">
                        <div>
                          <p className="font-medium">Dividend #{x.action}</p>
                          <p className="text-sm text-black/50">{x.time ? `${date(x.time)} · ` : ""}paid on {x.chain}</p>
                        </div>
                        <p className="font-semibold text-emerald-700">+{n(x.amount, 6)} kUSD ↗</p>
                      </a>
                    ))}
                  </div>
                )}
                {p.autoRepay > 0 && <p className="mt-3 text-sm text-black/60">Auto-repay is on: {p.autoRepay / 100}% of your dividends go to your loan.</p>}
              </section>
            </>
          )
        )}

        {/* company actions */}
        <section className="mt-8">
          <H t={`What the company announced (${sym})`} s="Dividends and splits. KARRYR carries them out on both chains by itself." />
          {acts.length === 0 ? (
            <p className="rounded-3xl border border-dashed border-black/10 bg-white/60 p-6 text-black/50">Nothing announced yet.</p>
          ) : (
            <div className="grid gap-3 md:grid-cols-2">
              {acts.map((a) => (
                <div key={a.id} className="flex items-center justify-between rounded-3xl border border-black/5 bg-white p-5">
                  <div>
                    <p className="font-medium">{a.title}</p>
                    <p className="text-sm text-black/50">
                      {a.kind === "dividend"
                        ? `${a.total !== undefined ? n(a.total, 6) : "—"} kUSD total · payday ${date(a.when)}`
                        : `effective ${date(a.when)}`}
                    </p>
                  </div>
                  <span className={`rounded-full px-3 py-1 text-xs font-medium ${a.done ? "bg-emerald-50 text-emerald-700" : a.status === "none" ? "bg-black/5 text-black/50" : "bg-amber-50 text-amber-700"}`}>
                    {a.status === "none" ? "Refused (overlapped)" : a.status}
                  </span>
                </div>
              ))}
            </div>
          )}
        </section>

        {/* actions */}
        {d && (
          <section className="mt-8">
            <H t="Do something" s="These send a real transaction from your wallet. You approve each one in your wallet app." />
            <ActionCards
              symbol={sym}
              base={{ stock: d.baseSepolia.stock, bridge: d.baseSepolia.bridge, payout: d.baseSepolia.payout }}
              uni={{ stock: d.unichainSepolia.stock, bridge: d.unichainSepolia.bridge, payout: d.unichainSepolia.payout }}
              mandates={d.mandates?.address}
              mult={p?.chains[0]?.mult ?? h?.mult ?? 10n ** 18n}
            />
          </section>
        )}

        <section className="mt-8 rounded-3xl border border-black/5 bg-white p-6">
          <H t="Words you’ll see" s="" />
          <dl className="grid gap-4 text-sm md:grid-cols-2">
            <G t="Chain" b="A blockchain. This stock lives on two: Base and Unichain. You can move shares between them." />
            <G t="kUSD" b="The test dollar dividends are paid in." />
            <G t="Dividend" b="Money the company pays per share. KARRYR finds you on either chain and pays you." />
            <G t="Split" b="1 share becomes several cheaper ones. Your total value doesn’t change." />
            <G t="Pledged on loan" b="Shares you put up as security for a loan. You still get their dividends." />
            <G t="Drain guard" b="On protected stocks, a robot watches the dividend money on both chains. If money leaves without a payment behind it, payouts freeze on every chain until the company checks. Nobody’s money is moved." />
            <G t="Robot fuel" b="KARRYR runs on Reactive Network and pays for its work in lREACT. Low fuel means it may miss events." />
          </dl>
          <p className="mt-5 text-sm text-black/50">
            Want the full technical detail? <Link href={`/ledger?asset=${sym}`} className="underline">Open the Advanced view</Link>.
          </p>
        </section>
      </main>
      <Footer />
    </div>
  );
}

function Pill({ ok, yes, no }: { ok: boolean; yes: string; no: string }) {
  return (
    <span className={`rounded-full px-3 py-1 ${ok ? "bg-emerald-50 text-emerald-800" : "bg-rose-50 text-rose-700"}`}>
      {ok ? "✓ " : "! "}
      {ok ? yes : no}
    </span>
  );
}
function Big({ k, v, sub }: { k: string; v: string; sub: string }) {
  return (
    <div className="rounded-3xl border border-black/5 bg-white p-6">
      <p className="text-sm text-black/50">{k}</p>
      <p className="mt-2 text-3xl font-semibold tracking-tight">{v}</p>
      <p className="mt-1 text-sm text-black/40">{sub}</p>
    </div>
  );
}
function Mini({ k, v }: { k: string; v: string }) {
  return (
    <div className="rounded-2xl bg-[#f4f3ef] p-3">
      <p className="text-xs text-black/40">{k}</p>
      <p className="mt-1 font-semibold">{v}</p>
    </div>
  );
}
function H({ t, s }: { t: string; s: string }) {
  return (
    <div className="mb-4">
      <h2 className="text-xl font-semibold tracking-tight">{t}</h2>
      {s && <p className="text-sm text-black/50">{s}</p>}
    </div>
  );
}
function G({ t, b }: { t: string; b: string }) {
  return (
    <div>
      <dt className="font-semibold">{t}</dt>
      <dd className="text-black/60">{b}</dd>
    </div>
  );
}
function Empty() {
  return (
    <div className="mt-8 rounded-3xl border border-black/5 bg-white p-10 text-center">
      <p className="text-2xl font-semibold tracking-tight">Connect your wallet to see your shares</p>
      <p className="mx-auto mt-2 max-w-md text-black/50">
        Or paste any wallet address above to look it up. Try Alice from the live test:{" "}
        <Link className="underline" href="/app?asset=kAMZN&addr=0x7D916FAcC556F88F89a78c7e6AFD6F513F231d90">see Alice</Link>.
      </p>
    </div>
  );
}
