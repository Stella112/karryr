import Link from "next/link";
import { current } from "@/lib/evidence";
import { actions, health } from "@/lib/portfolio";
import { Nav, Footer } from "./ui";

export const dynamic = "force-dynamic";

const FEATURED = "kAMZN";

export default async function Landing() {
  const d = current(FEATURED);
  const [h, acts] = d ? await Promise.all([health(d), actions(d)]) : [null, []];
  const div = acts.find((a) => a.kind === "dividend" && a.done);
  const split = acts.find((a) => a.kind === "split" && a.done);

  return (
    <div className="min-h-screen overflow-x-hidden bg-[#f4f3ef] text-[#16181d]">
      <Nav />

      {/* HERO */}
      <section className="mx-auto grid max-w-6xl items-center gap-12 px-6 pb-20 pt-14 md:grid-cols-2 md:pt-24">
        <div>
          <p className="mb-5 inline-flex items-center gap-2 rounded-full border border-black/10 bg-white/70 px-3 py-1 text-xs font-medium text-black/60">
            <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" /> Live on testnet · Base · Unichain · Reactive
          </p>
          <h1 className="text-5xl font-semibold leading-[1.05] tracking-tight md:text-6xl">
            Your shares.
            <br />
            <span className="text-black/40">Paid wherever they are.</span>
          </h1>
          <p className="mt-6 max-w-md text-lg leading-relaxed text-black/60">
            KARRYR is an automatic share office for stocks that live on more than one blockchain. It keeps the list of who owns what,
            pays every dividend to the right person, and handles stock splits — with nobody pressing buttons.
          </p>
          <div className="mt-8 flex flex-wrap gap-3">
            <Link href="/app" className="rounded-full bg-[#16181d] px-6 py-3 text-sm font-medium text-white hover:bg-black">
              Open dashboard →
            </Link>
            <a href="#how" className="rounded-full border border-black/15 bg-white px-6 py-3 text-sm font-medium hover:border-black/30">
              How it works
            </a>
          </div>
        </div>

        {/* phone-style card with real numbers from the live kAMZN run */}
        <div className="relative mx-auto w-full max-w-sm">
          <div className="absolute -inset-6 rounded-[3rem] bg-gradient-to-br from-emerald-200/60 via-sky-200/50 to-amber-100/60 blur-2xl" />
          <div className="relative rounded-[2.2rem] border border-black/10 bg-white p-6 shadow-xl">
            <div className="flex items-center justify-between text-xs text-black/50">
              <span>Alice · live test</span>
              <span className="rounded-full bg-emerald-50 px-2 py-0.5 text-emerald-700">paid</span>
            </div>
            <p className="mt-5 text-xs uppercase tracking-wider text-black/40">Dividend received</p>
            <p className="mt-1 text-4xl font-semibold tracking-tight">+50 kUSD</p>
            <p className="mt-1 text-sm text-black/50">while her shares were moving between chains</p>
            <div className="mt-6 space-y-3">
              <Row l="Shares moving Base → Unichain" r="100 kAMZN" />
              <Row l="A simple snapshot would pay" r={<span className="text-rose-600">0 kUSD</span>} />
              <Row l="KARRYR paid" r={<span className="text-emerald-700">50 kUSD</span>} />
            </div>
            <div className="mt-6 grid grid-cols-2 gap-2 text-center text-xs">
              <div className="rounded-2xl bg-[#f4f3ef] p-3">
                <p className="text-black/40">Books balance</p>
                <p className="mt-1 font-semibold">{h?.booksBalance ? "Yes ✓" : "—"}</p>
              </div>
              <div className="rounded-2xl bg-[#f4f3ef] p-3">
                <p className="text-black/40">Robot status</p>
                <p className="mt-1 font-semibold">{h?.funded ? "Running" : "Needs fuel"}</p>
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* PROBLEM */}
      <section className="border-y border-black/5 bg-white">
        <div className="mx-auto max-w-6xl px-6 py-20">
          <h2 className="max-w-2xl text-3xl font-semibold tracking-tight md:text-4xl">
            Tokens move. <span className="text-black/40">Dividends usually don’t follow.</span>
          </h2>
          <div className="mt-10 grid gap-4 md:grid-cols-3">
            <Card t="Moving between chains" b="If your shares are travelling from one blockchain to another on payday, a normal snapshot sees them nowhere — and pays you nothing." />
            <Card t="Used in DeFi" b="Lend your shares, put them in a pool or a vault, and the dividend goes to that contract instead of you." />
            <Card t="Stock splits" b="When 1 share becomes 10, lenders that don’t notice think you suddenly got poorer — and can sell your shares." />
          </div>
        </div>
      </section>

      {/* PEOPLE */}
      <section className="mx-auto max-w-6xl px-6 py-20">
        <p className="text-sm font-medium text-black/50">Tested live with five people</p>
        <h2 className="mt-2 max-w-2xl text-3xl font-semibold tracking-tight md:text-4xl">Same payday. Five different situations. Everyone paid right.</h2>
        <div className="mt-10 grid gap-4 md:grid-cols-2 lg:grid-cols-3">
          <Person n="Alice" s="Moving her shares to another chain on payday." r="Paid 50 kUSD. A simple snapshot paid 0." />
          <Person n="Bob" s="Has a loan, and asked: “use my dividends to repay it.”" r="50 kUSD went straight to his loan. Debt 100 → 50." />
          <Person n="Dami" s="Her shares are locked in a vesting plan." r="Still paid 40 kUSD — to her, not the plan." />
          <Person n="Ezra" s="Received shares as a gift he hadn’t claimed yet." r="Claimed later and received his 20 kUSD." />
          <Person n="Chidi" s="Borrowed against his shares, then a 10-for-1 split." r="KARRYR knew he was still worth the same. No liquidation." />
          <div className="flex flex-col justify-between rounded-3xl bg-[#16181d] p-6 text-white">
            <p className="text-lg font-medium">Every step is on-chain and linked.</p>
            <Link href="/evidence?run=demo-five-1796426699.json" className="mt-6 text-sm text-white/70 hover:text-white">
              See the transactions →
            </Link>
          </div>
        </div>
      </section>

      {/* HOW (Reactive Omni) */}
      <section id="how" className="bg-[#16181d] text-white">
        <div className="mx-auto max-w-6xl px-6 py-20">
          <p className="text-sm font-medium text-emerald-300">How it works · powered by Reactive Network</p>
          <h2 className="mt-2 max-w-3xl text-3xl font-semibold tracking-tight md:text-4xl">
            A robot on its own chain watches both blockchains and gives the instructions.
          </h2>
          <p className="mt-4 max-w-2xl text-white/60">
            There is no company server running KARRYR. The “brain” is a smart contract on Reactive Network (Lasna testnet). Reactive
            lets a contract <em>listen</em> to events on other chains and <em>send</em> transactions back to them — automatically.
          </p>
          <ol className="mt-12 grid gap-4 md:grid-cols-4">
            <Step k="1" t="Something happens" b="Someone moves shares, a company announces a dividend, a loan is repaid — on Base or Unichain. Each emits an event." />
            <Step k="2" t="The robot hears it" b="KarryrRegister on Reactive is subscribed to those events on both chains. Reactive delivers each one to it within seconds." />
            <Step k="3" t="It updates the books" b="It records who owns what on each chain at every moment, and checks that shares on both chains always add up." />
            <Step k="4" t="It sends instructions" b="Using Reactive’s cross-chain callbacks, it tells each chain what to do: deliver shares, set up payments, apply a split." />
          </ol>
          <div className="mt-6 grid gap-4 md:grid-cols-2 lg:grid-cols-4">
            <Mini t="A drain guard" b="A third Reactive contract watches the dividend money on every chain. If money leaves without a payment behind it, it freezes payouts on all chains at once — before an attacker reaches the next one." />
            <Mini t="Built-in clock" b="Reactive’s cron events wake the robot on a timer, so record dates and paydays happen on time without anyone triggering them." />
            <Mini t="A watchdog" b="A second Reactive contract checks every instruction was confirmed, and resends it if a message got lost." />
            <Mini t="Pay-as-you-go fuel" b="Each Reactive contract holds a little lREACT to pay for its work. If it runs out it stops hearing events — so the app shows its fuel level." />
          </div>
          <p className="mt-10 text-sm text-white/50">
            Measured live: instructions reach the other chain in about 3 seconds; a full move between chains about 38 seconds (including a
            deliberate 30-second safety delay).
          </p>
        </div>
      </section>

      {/* LIVE */}
      <section className="mx-auto max-w-6xl px-6 py-20">
        <h2 className="text-3xl font-semibold tracking-tight md:text-4xl">Live right now</h2>
        <p className="mt-2 text-black/50">Read from the blockchain as this page loaded ({FEATURED} test stock).</p>
        <div className="mt-8 grid gap-4 md:grid-cols-4">
          <Stat k="Books balance across both chains" v={h?.booksBalance ? "Yes ✓" : "No"} />
          <Stat k="Shares issued" v={h ? Number((h.totalIssued * h.mult) / 10n ** 36n).toLocaleString("en-US") : "—"} />
          <Stat k="Last dividend" v={div ? `${Number((div.paid ?? 0n) / 10n ** 6n).toLocaleString("en-US")} kUSD paid` : "—"} />
          <Stat k="Last split" v={split ? split.title.replace(" stock split", "") + " · done" : "—"} />
        </div>
      </section>

      {/* WHO */}
      <section className="border-t border-black/5 bg-white">
        <div className="mx-auto grid max-w-6xl gap-4 px-6 py-20 md:grid-cols-3">
          <Card t="For shareholders" b="Hold, move, lend or pledge your shares freely. Your dividends still find you — or go wherever you tell them, like paying off a loan." />
          <Card t="For companies" b="Announce a dividend or split once. KARRYR finds every holder on every chain and handles the rest, with a report of who was paid." />
          <Card t="For DeFi apps" b="Lending markets, pools and vaults can plug in so their users keep their dividends and loans stay correct after splits." />
        </div>
        <div className="mx-auto max-w-6xl px-6 pb-20">
          <div className="flex flex-col items-start justify-between gap-6 rounded-3xl bg-[#f4f3ef] p-10 md:flex-row md:items-center">
            <div>
              <p className="text-2xl font-semibold tracking-tight">See it with your own wallet.</p>
              <p className="mt-1 text-black/50">Connect, or paste any address, to see shares and dividends on both chains.</p>
            </div>
            <Link href="/app" className="rounded-full bg-[#16181d] px-6 py-3 text-sm font-medium text-white hover:bg-black">Open dashboard →</Link>
          </div>
        </div>
      </section>
      <Footer />
    </div>
  );
}

function Row({ l, r }: { l: string; r: React.ReactNode }) {
  return (
    <div className="flex items-center justify-between border-b border-black/5 pb-3 text-sm last:border-0">
      <span className="text-black/50">{l}</span>
      <span className="font-medium">{r}</span>
    </div>
  );
}
function Card({ t, b }: { t: string; b: string }) {
  return (
    <div className="rounded-3xl border border-black/5 bg-[#f9f8f5] p-6">
      <p className="text-lg font-semibold">{t}</p>
      <p className="mt-2 leading-relaxed text-black/60">{b}</p>
    </div>
  );
}
function Person({ n, s, r }: { n: string; s: string; r: string }) {
  return (
    <div className="rounded-3xl border border-black/5 bg-white p-6">
      <div className="flex items-center gap-3">
        <span className="flex h-9 w-9 items-center justify-center rounded-full bg-[#16181d] text-sm font-semibold text-white">{n[0]}</span>
        <p className="text-lg font-semibold">{n}</p>
      </div>
      <p className="mt-3 text-black/60">{s}</p>
      <p className="mt-3 text-sm font-medium text-emerald-700">{r}</p>
    </div>
  );
}
function Step({ k, t, b }: { k: string; t: string; b: string }) {
  return (
    <li className="rounded-3xl border border-white/10 bg-white/5 p-6">
      <span className="flex h-8 w-8 items-center justify-center rounded-full bg-emerald-300 text-sm font-semibold text-[#16181d]">{k}</span>
      <p className="mt-4 font-semibold">{t}</p>
      <p className="mt-2 text-sm leading-relaxed text-white/60">{b}</p>
    </li>
  );
}
function Mini({ t, b }: { t: string; b: string }) {
  return (
    <div className="rounded-3xl border border-white/10 p-6">
      <p className="font-semibold">{t}</p>
      <p className="mt-2 text-sm leading-relaxed text-white/60">{b}</p>
    </div>
  );
}
function Stat({ k, v }: { k: string; v: string }) {
  return (
    <div className="rounded-3xl border border-black/5 bg-white p-6">
      <p className="text-sm text-black/50">{k}</p>
      <p className="mt-2 text-2xl font-semibold tracking-tight">{v}</p>
    </div>
  );
}
