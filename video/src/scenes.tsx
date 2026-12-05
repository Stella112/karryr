import React from "react";
import { AbsoluteFill, Img, interpolate, spring, staticFile, useCurrentFrame, useVideoConfig } from "remotion";
import { Appear, at, Bg, Box, Browser, C, Chain, clamp, Explorer, H1, Kicker, Logo, MONO, Pill, SANS, useIn } from "./ui";

const BS_B = "base-sepolia.blockscout.com/tx/";
const BS_U = "unichain-sepolia.blockscout.com/tx/";
const short = (h: string) => `${h.slice(0, 10)}…${h.slice(-6)}`;

/* ======================================================================= 1 HOOK */
export function Hook() {
  const f = useCurrentFrame();
  const id = "hook";
  const stops = [
    { n: "Base", c: C.base, x: 260 },
    { n: "Unichain", c: C.uni, x: 720 },
    { n: "Lending pool", c: C.amber, x: 1180 },
    { n: "Vault", c: C.lasna, x: 1640 },
  ];
  const hopEnd = at(id, "but");
  // the coin hops between places until "But"
  const k = Math.min(f, hopEnd) / 22;
  const i = Math.floor(k) % 4;
  const j = (i + 1) % 4;
  const frac = Math.min(1, (k % 1) * 1.6);
  const cx = interpolate(frac, [0, 1], [stops[i].x, stops[j].x]);
  const cy = 520 - Math.sin(frac * Math.PI) * 140;
  const wrong = at(id, "wrong");
  const nobody = at(id, "nobody");
  const liq = at(id, "liquidate");
  const stamp = useIn(liq, 12);
  return (
    <AbsoluteFill>
      <Bg />
      <AbsoluteFill style={{ padding: "90px 120px" }}>
        <Appear at={4}>
          <H1 size={70}>
            Tokenized stocks live on <span style={{ color: C.green }}>many chains.</span>
          </H1>
        </Appear>
        <Appear at={at(id, "in", 0)}>
          <div style={{ fontFamily: SANS, fontSize: 34, color: C.muted, marginTop: 18 }}>In bridges. In loans. In vaults.</div>
        </Appear>
      </AbsoluteFill>
      {stops.map((s) => (
        <div key={s.n} style={{ position: "absolute", left: s.x - 150, top: 560 }}>
          <Appear at={6 + stops.indexOf(s) * 5}>
            <div style={{ width: 300, padding: "20px 0", textAlign: "center", borderRadius: 22, border: `2px solid ${s.c}`, background: "rgba(255,255,255,0.04)", color: "white", fontFamily: SANS, fontSize: 30, fontWeight: 700, boxShadow: `0 0 40px ${s.c}40` }}>{s.n}</div>
          </Appear>
        </div>
      ))}
      {/* the share */}
      <div style={{ position: "absolute", left: cx - 46, top: cy - 46, width: 92, height: 92, borderRadius: 46, background: "linear-gradient(135deg,#fff,#cfd6e4)", boxShadow: "0 0 50px rgba(255,255,255,0.45)", display: "flex", alignItems: "center", justifyContent: "center", fontFamily: SANS, fontWeight: 800, fontSize: 22, color: C.ink, opacity: f < hopEnd + 8 ? 1 : interpolate(f, [hopEnd + 8, hopEnd + 20], [1, 0.25], clamp) }}>
        kAAPL
      </div>
      {/* the failure */}
      <div style={{ position: "absolute", left: 120, top: 740, display: "flex", gap: 26 }}>
        <Appear at={at(id, "dividend")}>
          <Pill color={C.amber} size={30}>Dividend day · Split day</Pill>
        </Appear>
        <Appear at={wrong}>
          <Pill color={C.red} size={30}>✗ pays the wrong person</Pill>
        </Appear>
        <Appear at={nobody}>
          <Pill color={C.red} size={30}>✗ pays nobody</Pill>
        </Appear>
      </div>
      <div style={{ position: "absolute", left: 1180 - 210, top: 430, opacity: Math.min(stamp, 1), transform: `rotate(-10deg) scale(${2 - stamp})` }}>
        <div style={{ padding: "14px 30px", border: `6px solid ${C.red}`, borderRadius: 14, color: C.red, fontFamily: SANS, fontWeight: 900, fontSize: 64, letterSpacing: 4, background: "rgba(11,13,18,0.85)" }}>LIQUIDATED</div>
      </div>
      <Appear at={liq + 8} style={{ position: "absolute", left: 120, top: 860 }}>
        <div style={{ fontFamily: SANS, fontSize: 34, color: "white" }}>…people who did nothing wrong.</div>
      </Appear>
    </AbsoluteFill>
  );
}

/* ======================================================================= 2 SOLUTION */
export function Solution() {
  const f = useCurrentFrame();
  const id = "solution";
  const site = at(id, "keeps");
  const lift = useIn(site, 20);
  const logoUp = interpolate(lift, [0, 1], [0, -225]);
  return (
    <AbsoluteFill>
      <Bg dark={false} />
      <AbsoluteFill style={{ alignItems: "center", paddingTop: 250, transform: `translateY(${logoUp}px)` }}>
        <Appear at={3} scale={0.6}>
          <Logo size={150} dark={false} />
        </Appear>
        <Appear at={at(id, "an")}>
          <div style={{ fontFamily: SANS, fontSize: 40, fontWeight: 600, color: C.ink, marginTop: 34, textAlign: "center" }}>
            An on-chain transfer agent, running entirely on <span style={{ color: C.lasna }}>Reactive Network</span>
          </div>
        </Appear>
      </AbsoluteFill>
      <div style={{ position: "absolute", left: 470, top: 1080 - lift * 745, opacity: Math.min(1, lift * 1.4) }}>
        <Browser src="shots/site-hero.png" url="karryr.vercel.app" w={980} h={551} />
      </div>
      <div style={{ position: "absolute", right: 50, top: 420, display: "flex", flexDirection: "column", gap: 22, alignItems: "flex-end" }}>
        <Appear at={at(id, "servers")} x={60} y={0}>
          <Pill color={C.green} dark={false} size={30}>✓ No servers</Pill>
        </Appear>
        <Appear at={at(id, "keepers")} x={60} y={0}>
          <Pill color={C.green} dark={false} size={30}>✓ No keepers</Pill>
        </Appear>
        <Appear at={at(id, "buttons")} x={60} y={0}>
          <Pill color={C.green} dark={false} size={30}>✓ No buttons</Pill>
        </Appear>
      </div>
      <div style={{ position: "absolute", left: 40, top: 420, display: "flex", flexDirection: "column", gap: 22, opacity: interpolate(f, [at(id, "official"), at(id, "official") + 10], [0, 1], clamp) }}>
        <Appear at={at(id, "official")} x={-60} y={0}>
          <Pill color={C.ink} dark={false} size={26}>📒 One book, all chains</Pill>
        </Appear>
        <Appear at={at(id, "dividend")} x={-60} y={0}>
          <Pill color={C.ink} dark={false} size={26}>💸 Every dividend</Pill>
        </Appear>
        <Appear at={at(id, "split")} x={-60} y={0}>
          <Pill color={C.ink} dark={false} size={26}>✂️ Every split</Pill>
        </Appear>
      </div>
    </AbsoluteFill>
  );
}

/* ======================================================================= 3 ALICE */
export function Alice() {
  const f = useCurrentFrame();
  const id = "alice";
  const moved = at(id, "moved");
  const rec = at(id, "seven");
  const snap = at(id, "normal");
  const kar = at(id, "karryr");
  const real = at(id, "that's");
  const travel = interpolate(f, [moved, rec + 50], [0, 1], clamp);
  const toExplorer = useIn(real, 22);
  const diagram = 1 - toExplorer;
  return (
    <AbsoluteFill>
      <Bg />
      <div style={{ position: "absolute", inset: 0, opacity: diagram, transform: `scale(${1 - toExplorer * 0.08})` }}>
        <div style={{ position: "absolute", left: 120, top: 80 }}>
          <Kicker>The wow · live on testnet</Kicker>
          <H1 size={64} style={{ marginTop: 10 }}>Alice is mid-bridge on the record date.</H1>
        </div>
        <div style={{ position: "absolute", left: 140, top: 300 }}>
          <Chain name="Base" color={C.base} sub="Alice sends 100 shares" w={360} glow={interpolate(f, [moved, moved + 20], [0, 1], clamp) * (1 - travel)} />
        </div>
        <div style={{ position: "absolute", left: 1420, top: 300 }}>
          <Chain name="Unichain" color={C.uni} sub="arrives after the cut" w={360} glow={travel > 0.97 ? 1 : 0} />
        </div>
        {/* bridge track */}
        <div style={{ position: "absolute", left: 520, top: 372, width: 880, height: 6, borderRadius: 3, background: "rgba(255,255,255,0.12)" }} />
        <div style={{ position: "absolute", left: 520 + travel * 840, top: 340, width: 70, height: 70, borderRadius: 35, background: "white", boxShadow: "0 0 40px white", display: "flex", alignItems: "center", justifyContent: "center", fontFamily: SANS, fontWeight: 800, fontSize: 22, color: C.ink, opacity: f >= moved ? 1 : 0 }}>100</div>
        {/* record date marker */}
        <Appear at={rec} y={-20} style={{ position: "absolute", left: 930, top: 250 }}>
          <div style={{ width: 4, height: 260, background: C.amber, margin: "0 auto", boxShadow: `0 0 20px ${C.amber}` }} />
          <div style={{ fontFamily: SANS, fontWeight: 700, fontSize: 24, color: C.amber, textAlign: "center", marginTop: 8, marginLeft: -120, width: 244 }}>RECORD DATE</div>
          <div style={{ fontFamily: SANS, fontSize: 20, color: C.muted, textAlign: "center", marginLeft: -120, width: 244 }}>shares in flight, 7 s</div>
        </Appear>
        <div style={{ position: "absolute", left: 140, top: 640, display: "flex", gap: 40 }}>
          <Appear at={snap}>
            <div style={{ width: 760, padding: 34, borderRadius: 28, background: "rgba(244,63,94,0.08)", border: `2px solid ${C.red}`, fontFamily: SANS, color: "white" }}>
              <div style={{ fontSize: 26, color: C.muted }}>A normal snapshot</div>
              <div style={{ fontSize: 30, marginTop: 10 }}>Base 0 · Unichain 0</div>
              <div style={{ fontSize: 64, fontWeight: 800, color: C.red, marginTop: 6 }}>pays $0</div>
            </div>
          </Appear>
          <Appear at={kar}>
            <div style={{ width: 760, padding: 34, borderRadius: 28, background: "rgba(16,185,129,0.10)", border: `2px solid ${C.green}`, boxShadow: `0 0 60px ${C.green}50`, fontFamily: SANS, color: "white" }}>
              <div style={{ fontSize: 26, color: C.muted }}>KARRYR</div>
              <div style={{ fontSize: 30, marginTop: 10 }}>100 in flight → counted on Unichain</div>
              <div style={{ fontSize: 64, fontWeight: 800, color: C.green, marginTop: 6 }}>pays 50 kUSD</div>
            </div>
          </Appear>
        </div>
      </div>
      <div style={{ position: "absolute", left: 160, top: 70 + (1 - toExplorer) * 900, opacity: toExplorer }}>
        <Explorer src="shots/x-uni-alice-paid.png" imgH={1629} url={BS_U + "0x9e4e97a5e7bc607f493d8b71a30b5a3bd8fa63591282eb545ca8892b4fe12008"} w={1600} h={800} focus={{ x: 515, y: 808, w: 430, h: 40 }} zoomAt={real + 14} zoomTo={0.55} />
      </div>
      <Appear at={real + 30} style={{ position: "absolute", left: 160, top: 900 }}>
        <Pill color={C.uni} size={26}>Unichain Sepolia · real transaction {short("0x9e4e97a5e7bc607f493d8b71a30b5a3bd8fa63591282eb545ca8892b4fe12008")} · 50 kUSD → Alice</Pill>
      </Appear>
    </AbsoluteFill>
  );
}

/* ======================================================================= 4 TEASER */
export function Teaser() {
  const f = useCurrentFrame();
  const id = "teaser";
  const one = at(id, "one");
  const two = at(id, "two");
  const flash = 0.5 + 0.5 * Math.sin(f / 3);
  const card = (name: string, color: string, t: number, label: string) => {
    const p = useIn(t, 14);
    return (
      <div style={{ width: 620, height: 330, borderRadius: 30, position: "relative", overflow: "hidden", border: `3px solid ${p > 0.5 ? "#7dd3fc" : color}`, background: p > 0.5 ? "rgba(125,211,252,0.12)" : "rgba(255,255,255,0.04)", boxShadow: p > 0.5 ? "0 0 80px rgba(125,211,252,0.5)" : "none", fontFamily: SANS, color: "white", padding: 40 }}>
        <div style={{ fontSize: 40, fontWeight: 700 }}>{name}</div>
        <div style={{ fontSize: 26, color: C.muted, marginTop: 6 }}>dividend payouts</div>
        <div style={{ position: "absolute", left: 40, bottom: 40, fontSize: 70, fontWeight: 900, letterSpacing: 4, color: "#7dd3fc", opacity: Math.min(p, 1), transform: `scale(${1.6 - 0.6 * Math.min(p, 1)})`, transformOrigin: "left bottom" }}>❄ FROZEN</div>
        <div style={{ position: "absolute", right: 40, bottom: 52, fontSize: 48, fontWeight: 800, color: "white", opacity: Math.min(p, 1) }}>{label}</div>
      </div>
    );
  };
  return (
    <AbsoluteFill>
      <Bg />
      <AbsoluteFill style={{ background: `radial-gradient(circle at 50% 40%, rgba(244,63,94,${0.18 * flash * interpolate(f, [0, 20, one, one + 20], [0, 1, 1, 0], clamp)}), transparent 60%)` }} />
      <div style={{ position: "absolute", left: 0, right: 0, top: 120, textAlign: "center" }}>
        <Appear at={4}>
          <Kicker color={C.red}>⚠ Drain detected on one chain</Kicker>
        </Appear>
        <Appear at={at(id, "freezes")}>
          <H1 size={72} style={{ marginTop: 16 }}>Payouts freeze on every chain.</H1>
        </Appear>
      </div>
      <div style={{ position: "absolute", left: 0, right: 0, top: 470, display: "flex", justifyContent: "center", gap: 70 }}>
        {card("Base", C.base, one, "+1 s")}
        {card("Unichain", C.uni, two, "+2 s")}
      </div>
    </AbsoluteFill>
  );
}

/* ======================================================================= 5 FIVE PEOPLE */
const PEOPLE = [
  { n: "Alice", s: "Mid-bridge at the record date", r: "Paid 50 kUSD on Unichain", key: "" },
  { n: "Bob", s: "Shares locked as loan collateral", r: "Paid Bob · Aave debt 100 → 50", key: "bob" },
  { n: "Dami", s: "Unvested grant", r: "Paid to Dami, not the vesting contract", key: "dami" },
  { n: "Ezra", s: "Unclaimed gift link", r: "Held, then delivered on claim", key: "ezra" },
  { n: "Chidi", s: "Borrowing through a split", r: "Safe (next)", key: "" },
];
export function Five() {
  const f = useCurrentFrame();
  const id = "five";
  const bob = at(id, "bob");
  const same = at(id, "same");
  const dami = at(id, "dami");
  const ezra = at(id, "ezra");
  const exIn = useIn(bob + 20, 20);
  const exOut = interpolate(f, [dami - 6, dami + 8], [1, 0], clamp);
  const active = f >= ezra ? 3 : f >= dami ? 2 : f >= bob ? 1 : -1;
  return (
    <AbsoluteFill>
      <Bg dark={false} />
      <div style={{ position: "absolute", left: 120, top: 70 }}>
        <Appear at={2}>
          <Kicker color={C.ink}>One record date · five people · two chains</Kicker>
        </Appear>
        <Appear at={at(id, "nobody")}>
          <H1 color={C.ink} size={58} style={{ marginTop: 10 }}>
            Nobody claimed a thing. <span style={{ color: C.green }}>Everyone was paid right.</span>
          </H1>
        </Appear>
      </div>
      <div style={{ position: "absolute", left: 120, right: 120, top: 270, display: "flex", gap: 22 }}>
        {PEOPLE.map((p, i) => {
          const on = i === active;
          const done = i === 0 || (i >= 1 && i <= 3 && active >= i);
          return (
            <Appear key={p.n} at={at(id, "five") + i * 4} style={{ flex: 1 }}>
              <div style={{ height: 250, borderRadius: 26, padding: 26, background: on ? C.ink : "white", color: on ? "white" : C.ink, boxShadow: on ? `0 30px 80px rgba(0,0,0,0.25), 0 0 0 3px ${C.green}` : "0 10px 30px rgba(0,0,0,0.06)", transform: `translateY(${on ? -14 : 0}px)`, fontFamily: SANS }}>
                <div style={{ display: "flex", alignItems: "center", gap: 14 }}>
                  <div style={{ width: 46, height: 46, borderRadius: 23, background: on ? "white" : C.ink, color: on ? C.ink : "white", display: "flex", alignItems: "center", justifyContent: "center", fontWeight: 800, fontSize: 22 }}>{p.n[0]}</div>
                  <div style={{ fontSize: 32, fontWeight: 700 }}>{p.n}</div>
                </div>
                <div style={{ fontSize: 21, marginTop: 16, opacity: 0.65, lineHeight: 1.3 }}>{p.s}</div>
                <div style={{ fontSize: 22, marginTop: 14, fontWeight: 700, color: done ? C.green : on ? "white" : "rgba(0,0,0,0.35)" }}>{done ? "✓ " : ""}{p.r}</div>
              </div>
            </Appear>
          );
        })}
      </div>
      {/* Bob's real transaction */}
      <div style={{ position: "absolute", left: 160, top: 580 + (1 - exIn) * 500, opacity: Math.min(exIn, 1) * exOut }}>
        <Explorer src="shots/x-base-bob-paid.png" imgH={1923} url={BS_B + "0xaa4459326a3624c0bddb35b4e6a89b7dfcb8fc44f2c172b1d8751053951a67e2"} w={1600} h={460} focus={f < same + 10 ? { x: 275, y: 176, w: 400, h: 42 } : { x: 300, y: 1031, w: 900, h: 42 }} zoomAt={f < same + 10 ? bob + 26 : same + 10} zoomTo={0.6} startY={120} />
      </div>
      <Appear at={same} out={dami - 6} style={{ position: "absolute", left: 160, top: 1000 }}>
        <Pill color={C.base} dark={false} size={24}>Base Sepolia · Bob's payout tx · Aave debt token burned in the same transaction</Pill>
      </Appear>
      {/* Dami / Ezra detail */}
      <Appear at={dami} style={{ position: "absolute", left: 120, right: 120, top: 640 }}>
        <div style={{ display: "flex", gap: 30 }}>
          <div style={{ flex: 1, borderRadius: 26, padding: 34, background: "white", fontFamily: SANS, color: C.ink, boxShadow: "0 10px 30px rgba(0,0,0,0.06)" }}>
            <div style={{ fontSize: 26, opacity: 0.5 }}>Dami · 80 unvested shares in a vesting contract</div>
            <div style={{ fontSize: 46, fontWeight: 800, marginTop: 10 }}>
              Vesting contract <span style={{ color: C.red }}>0</span> · Dami <span style={{ color: C.green }}>40 kUSD</span>
            </div>
          </div>
          <Appear at={ezra} style={{ flex: 1 }}>
            <div style={{ borderRadius: 26, padding: 34, background: "white", fontFamily: SANS, color: C.ink, boxShadow: "0 10px 30px rgba(0,0,0,0.06)" }}>
              <div style={{ fontSize: 26, opacity: 0.5 }}>Ezra · 40 shares behind an unclaimed gift link</div>
              <div style={{ fontSize: 46, fontWeight: 800, marginTop: 10 }}>
                Held 20 kUSD → <span style={{ color: C.green }}>delivered on claim</span>
              </div>
            </div>
          </Appear>
        </div>
      </Appear>
    </AbsoluteFill>
  );
}

/* ======================================================================= 6 SPLIT */
export function Split() {
  const f = useCurrentFrame();
  const id = "split";
  const naive = at(id, "naive");
  const paused = at(id, "paused");
  const rescaled = at(id, "rescaled");
  const resumed = at(id, "resumed");
  const safe = at(id, "safe");
  const steps = [
    { t: "Pause", w: paused },
    { t: "Rescale loans & prices", w: rescaled },
    { t: "Resume when both confirm", w: resumed },
  ];
  const price = interpolate(f, [naive - 10, naive + 25], [100, 10], clamp);
  return (
    <AbsoluteFill>
      <Bg />
      <div style={{ position: "absolute", left: 120, top: 70 }}>
        <Appear at={2}>
          <Kicker color={C.amber}>10-for-1 stock split · Chidi has a loan</Kicker>
        </Appear>
        <Appear at={6}>
          <H1 size={64} style={{ marginTop: 10 }}>
            1 share → <span style={{ color: C.amber }}>10 shares.</span> Same value.
          </H1>
        </Appear>
      </div>
      {/* naive lane */}
      <Appear at={naive - 4} style={{ position: "absolute", left: 120, top: 300 }}>
        <div style={{ width: 800, height: 600, borderRadius: 30, padding: 36, background: "rgba(244,63,94,0.06)", border: `2px solid ${C.red}66`, fontFamily: SANS, color: "white", position: "relative", overflow: "hidden" }}>
          <div style={{ fontSize: 30, fontWeight: 700 }}>A naive lending market</div>
          <div style={{ fontSize: 22, color: C.muted, marginTop: 6 }}>sees the price, not the split</div>
          <div style={{ fontSize: 26, marginTop: 40, color: C.muted }}>price per share</div>
          <div style={{ fontSize: 96, fontWeight: 800, color: price < 50 ? C.red : "white" }}>${price.toFixed(0)}</div>
          <div style={{ fontSize: 26, color: C.muted }}>"collateral lost 90%"</div>
          <div style={{ position: "absolute", left: 36, bottom: 36, opacity: interpolate(f, [naive + 20, naive + 30], [0, 1], clamp) }}>
            <div style={{ display: "inline-block", padding: "10px 24px", border: `5px solid ${C.red}`, borderRadius: 12, color: C.red, fontWeight: 900, fontSize: 52, transform: "rotate(-6deg)" }}>CHIDI LIQUIDATED</div>
          </div>
          <div style={{ position: "absolute", right: -40, bottom: 40, width: 420, opacity: interpolate(f, [naive + 30, naive + 40], [0, 1], clamp) }}>
            <Explorer src="shots/x-base-naive-liq.png" url={BS_B + "0xd75c51…ba0950"} w={420} h={250} />
          </div>
        </div>
      </Appear>
      {/* karryr lane */}
      <Appear at={paused - 6} style={{ position: "absolute", left: 1000, top: 300 }}>
        <div style={{ width: 800, height: 600, borderRadius: 30, padding: 36, background: "rgba(16,185,129,0.07)", border: `2px solid ${C.green}88`, fontFamily: SANS, color: "white" }}>
          <div style={{ fontSize: 30, fontWeight: 700 }}>KARRYR Sync, on both chains</div>
          <div style={{ display: "flex", flexDirection: "column", gap: 18, marginTop: 34 }}>
            {steps.map((s, i) => {
              const p = interpolate(f, [s.w, s.w + 10], [0, 1], clamp);
              return (
                <div key={s.t} style={{ display: "flex", alignItems: "center", gap: 20, opacity: 0.35 + 0.65 * p }}>
                  <div style={{ width: 54, height: 54, borderRadius: 27, background: p > 0.5 ? C.green : "rgba(255,255,255,0.1)", display: "flex", alignItems: "center", justifyContent: "center", fontWeight: 800, fontSize: 26 }}>{p > 0.5 ? "✓" : i + 1}</div>
                  <div style={{ fontSize: 34, fontWeight: 600 }}>{s.t}</div>
                  <div style={{ marginLeft: "auto", display: "flex", gap: 10 }}>
                    <Mini c={C.base} on={p > 0.5}>Base</Mini>
                    <Mini c={C.uni} on={p > 0.5}>Unichain</Mini>
                  </div>
                </div>
              );
            })}
          </div>
          <Appear at={safe} style={{ marginTop: 50 }}>
            <div style={{ fontSize: 56, fontWeight: 800, color: C.green }}>Chidi: healthy ✓</div>
            <div style={{ fontSize: 22, color: C.muted }}>KARRYR's own liquidate(Chidi) reverts: Healthy()</div>
          </Appear>
        </div>
      </Appear>
    </AbsoluteFill>
  );
}
const Mini = ({ c, on, children }: { c: string; on: boolean; children: React.ReactNode }) => (
  <div style={{ padding: "6px 14px", borderRadius: 999, fontSize: 18, fontWeight: 600, border: `2px solid ${c}`, background: on ? `${c}55` : "transparent", color: "white" }}>{children}</div>
);

/* ======================================================================= 7 HOW */
export function How() {
  const f = useCurrentFrame();
  const id = "how";
  const burn = at(id, "burn");
  const reacts = at(id, "reacts");
  const minted = at(id, "minted");
  const cron = at(id, "cron");
  const four = at(id, "four");
  const zero = at(id, "zero");
  const p1 = interpolate(f, [burn + 6, reacts], [0, 1], clamp);
  const p2 = interpolate(f, [reacts + 20, minted], [0, 1], clamp);
  const diagOut = interpolate(f, [cron - 8, cron + 6], [1, 0], clamp);
  const shotsOn = (t: number) => useIn(t, 20);
  const sB = shotsOn(burn + 6);
  const sL = shotsOn(reacts + 4);
  const sU = shotsOn(minted);
  const packet = (x: number, y: number, color: string, show: boolean) =>
    show ? <div style={{ position: "absolute", left: x - 14, top: y - 14, width: 28, height: 28, borderRadius: 14, background: color, boxShadow: `0 0 30px ${color}, 0 0 60px ${color}` }} /> : null;
  return (
    <AbsoluteFill>
      <Bg />
      <div style={{ position: "absolute", left: 120, top: 56 }}>
        <Appear at={2}>
          <Kicker color={C.lasna}>How it uses Reactive Network</Kicker>
        </Appear>
        <Appear at={at(id, "every")}>
          <H1 size={52} style={{ marginTop: 10 }}>
            Event on one chain → <span style={{ color: C.lasna }}>reaction on Reactive</span> → callback to the other.
          </H1>
        </Appear>
      </div>
      <div style={{ opacity: diagOut }}>
        <div style={{ position: "absolute", left: 120, top: 270 }}>
          <Chain name="Base" color={C.base} sub="burn 100 shares (event)" w={380} glow={interpolate(f, [burn, burn + 10, reacts], [0, 1, 0], clamp)} />
        </div>
        <div style={{ position: "absolute", left: 770, top: 250 }}>
          <Chain name="Reactive Lasna" color={C.lasna} sub="KarryrRegister reacts in < 1 s" w={400} glow={interpolate(f, [reacts - 4, reacts + 6, minted], [0, 1, 0.3], clamp)} />
        </div>
        <div style={{ position: "absolute", left: 1420, top: 270 }}>
          <Chain name="Unichain" color={C.uni} sub="mint 100 shares (callback)" w={380} glow={interpolate(f, [minted - 4, minted + 8], [0, 1], clamp)} />
        </div>
        {packet(500 + p1 * 270, 330, C.base, p1 > 0 && p1 < 1)}
        {packet(1170 + p2 * 250, 330, C.lasna, p2 > 0 && p2 < 1)}
        <div style={{ position: "absolute", top: 560, left: 120, right: 120, display: "flex", gap: 26 }}>
          <div style={{ opacity: Math.min(sB, 1), transform: `translateY(${(1 - sB) * 60}px)` }}>
            <Explorer src="shots/x-base-burn.png" url={BS_B + "0xe34f3f…ef59b5"} w={540} h={330} focus={{ x: 275, y: 176, w: 330, h: 42 }} zoomAt={burn + 30} zoomTo={0.75} />
            <Cap c={C.base}>Base · Burn 100 · 21:44:30</Cap>
          </div>
          <div style={{ opacity: Math.min(sL, 1), transform: `translateY(${(1 - sL) * 60}px)` }}>
            <Explorer src="shots/x-lasna-mintreq.png" imgH={3270} url={"lasna.reactscan.net/tx/0x94052b…d3495b"} w={540} h={330} focus={{ x: 230, y: 752, w: 1090, h: 70 }} zoomAt={reacts + 26} zoomTo={0.92} color={C.lasna} />
            <Cap c={C.lasna}>Lasna · reaction → callback CONFIRMED</Cap>
          </div>
          <div style={{ opacity: Math.min(sU, 1), transform: `translateY(${(1 - sU) * 60}px)` }}>
            <Explorer src="shots/x-uni-mint.png" url={BS_U + "0x0ae34a…460861"} w={540} h={330} focus={{ x: 275, y: 176, w: 330, h: 42 }} zoomAt={minted + 24} zoomTo={0.75} color={C.uni} />
            <Cap c={C.uni}>Unichain · Mint 100 · 21:45:04</Cap>
          </div>
        </div>
        <Appear at={minted + 20} style={{ position: "absolute", left: 120, top: 980 }}>
          <div style={{ fontFamily: SANS, fontSize: 22, color: C.muted }}>Measured over 25 transfers: reaction 0–1 s, callback to mint ≈ 3 s, end to end ≈ 38 s including a deliberate 30 s safety delay.</div>
        </Appear>
      </div>
      {/* the four reactive contracts */}
      <div style={{ position: "absolute", left: 120, right: 120, top: 280, display: "flex", gap: 26, opacity: interpolate(f, [cron, cron + 10], [0, 1], clamp) }}>
        {[
          { t: "KarryrRegister", b: "The official books. Hears every chain; cron wakes it for record dates and paydays.", c: C.lasna, w: cron },
          { t: "KarryrWatchdog", b: "Re-sends any instruction not confirmed in 90 s, with more gas.", c: C.amber, w: at(id, "watchdog") },
          { t: "KarryrGuard", b: "Watches the dividend money on every chain. Freezes on a drain.", c: "#7dd3fc", w: four },
          { t: "MandateAgent", b: "Dividend on Unichain repays a loan on Base.", c: C.green, w: four + 6 },
        ].map((x) => (
          <Appear key={x.t} at={x.w} style={{ flex: 1 }}>
            <div style={{ height: 330, borderRadius: 28, padding: 30, border: `2px solid ${x.c}`, background: "rgba(255,255,255,0.04)", boxShadow: `0 0 50px ${x.c}33`, fontFamily: SANS, color: "white" }}>
              <div style={{ fontSize: 22, color: x.c, fontWeight: 700, letterSpacing: 2 }}>REACTIVE CONTRACT</div>
              <div style={{ fontSize: 36, fontWeight: 800, marginTop: 12 }}>{x.t}</div>
              <div style={{ fontSize: 24, color: C.muted, marginTop: 14, lineHeight: 1.35 }}>{x.b}</div>
            </div>
          </Appear>
        ))}
      </div>
      <Appear at={zero} style={{ position: "absolute", left: 0, right: 0, top: 720, textAlign: "center" }}>
        <H1 size={110}>
          4 reactive contracts. <span style={{ color: C.green }}>0 servers.</span>
        </H1>
      </Appear>
    </AbsoluteFill>
  );
}
const Cap = ({ c, children }: { c: string; children: React.ReactNode }) => (
  <div style={{ marginTop: 12, fontFamily: SANS, fontSize: 21, fontWeight: 600, color: "white", display: "flex", alignItems: "center", gap: 10 }}>
    <span style={{ width: 12, height: 12, borderRadius: 6, background: c }} />
    {children}
  </div>
);

/* ======================================================================= 8 PROOF */
export function Proof() {
  const f = useCurrentFrame();
  const id = "proof";
  const eq = at(id, "base");
  const recheck = at(id, "before");
  const mismatch = at(id, "mismatch");
  const n = (to: number, t: number) => Math.round(interpolate(f, [t, t + 18], [0, to], clamp)).toLocaleString("en-US");
  const terms = [
    { k: "Base", v: 1420, c: C.base, t: eq },
    { k: "Unichain", v: 1100, c: C.uni, t: at(id, "unichain") },
    { k: "In flight", v: 0, c: C.amber, t: at(id, "flight") },
  ];
  const eqOut = interpolate(f, [recheck - 6, recheck + 8], [1, 0], clamp);
  return (
    <AbsoluteFill>
      <Bg dark={false} />
      <div style={{ position: "absolute", left: 120, top: 70 }}>
        <Appear at={2}>
          <Kicker color={C.ink}>KARRYR Proof · read live from the Register</Kicker>
        </Appear>
        <Appear at={4}>
          <H1 color={C.ink} size={64} style={{ marginTop: 10 }}>The books always balance.</H1>
        </Appear>
      </div>
      <div style={{ position: "absolute", left: 120, right: 120, top: 330, display: "flex", alignItems: "center", gap: 26, opacity: eqOut, fontFamily: SANS, color: C.ink }}>
        {terms.map((x, i) => (
          <React.Fragment key={x.k}>
            <Appear at={x.t}>
              <div style={{ width: 330, borderRadius: 28, padding: 30, background: "white", boxShadow: "0 10px 30px rgba(0,0,0,0.06)", borderTop: `6px solid ${x.c}` }}>
                <div style={{ fontSize: 26, opacity: 0.5 }}>{x.k}</div>
                <div style={{ fontSize: 76, fontWeight: 800 }}>{n(x.v, x.t)}</div>
              </div>
            </Appear>
            <Appear at={x.t + 4}>
              <div style={{ fontSize: 70, fontWeight: 300, opacity: 0.4 }}>{i < 2 ? "+" : "="}</div>
            </Appear>
          </React.Fragment>
        ))}
        <Appear at={at(id, "equals")}>
          <div style={{ width: 360, borderRadius: 28, padding: 30, background: C.ink, color: "white", boxShadow: `0 0 0 4px ${C.green}, 0 20px 60px rgba(16,185,129,0.35)` }}>
            <div style={{ fontSize: 26, opacity: 0.6 }}>Total issued</div>
            <div style={{ fontSize: 76, fontWeight: 800 }}>
              {n(2520, at(id, "equals"))} <span style={{ color: C.green }}>✓</span>
            </div>
          </div>
        </Appear>
      </div>
      <Appear at={at(id, "every")} out={recheck - 6} style={{ position: "absolute", left: 120, top: 620 }}>
        <div style={{ fontFamily: MONO, fontSize: 26, color: C.ink, background: "white", padding: "18px 26px", borderRadius: 18 }}>
          kGOOG ledger: 1,420 + 1,100 + 0 = 2,520 · invariantHolds() = true · dividend 1,160 = 1,160 allocated + 0 + 0
        </div>
      </Appear>
      {/* re-verification */}
      <div style={{ position: "absolute", left: 120, right: 120, top: 330, display: "flex", gap: 30, opacity: interpolate(f, [recheck, recheck + 10], [0, 1], clamp) }}>
        {[
          { n: "Base Payout", c: C.base },
          { n: "Unichain Payout", c: C.uni },
        ].map((x, i) => (
          <Appear key={x.n} at={recheck + i * 6} style={{ flex: 1 }}>
            <div style={{ borderRadius: 28, padding: 36, background: "white", borderTop: `6px solid ${x.c}`, fontFamily: SANS, color: C.ink, boxShadow: "0 10px 30px rgba(0,0,0,0.06)" }}>
              <div style={{ fontSize: 34, fontWeight: 700 }}>{x.n}</div>
              <div style={{ fontSize: 26, opacity: 0.6, marginTop: 10 }}>re-checks every holder, custodian and in-flight credit against its own timestamped records</div>
              <div style={{ fontSize: 34, fontWeight: 700, color: C.green, marginTop: 16 }}>match → funded → Ack</div>
            </div>
          </Appear>
        ))}
      </div>
      <Appear at={mismatch} style={{ position: "absolute", left: 120, right: 120, top: 700 }}>
        <div style={{ borderRadius: 28, padding: 34, background: "rgba(244,63,94,0.08)", border: `3px solid ${C.red}`, fontFamily: SANS, color: C.ink, display: "flex", alignItems: "center", gap: 30 }}>
          <div style={{ fontSize: 70 }}>🔒</div>
          <div>
            <div style={{ fontSize: 40, fontWeight: 800, color: C.red }}>One mismatch → no Ack → nothing is paid</div>
            <div style={{ fontSize: 24, opacity: 0.6 }}>A wrong snapshot can't move money. It stops, safely.</div>
          </div>
        </div>
      </Appear>
    </AbsoluteFill>
  );
}

/* ======================================================================= 9 GUARD */
export function Guard() {
  const f = useCurrentFrame();
  const id = "guard";
  const ann = at(id, "announced");
  const leaves = at(id, "leaves");
  const freezes = at(id, "freezes");
  const exploit = at(id, "exploit");
  const fb = at(id, "frozen", 0);
  const fu = at(id, "frozen", 1);
  const rev = at(id, "reviews");
  const diagOut = interpolate(f, [exploit - 8, exploit + 6], [1, 0], clamp);
  const coin = (start: number, ok: boolean, k: number) => {
    const p = interpolate(f, [start + k * 8, start + k * 8 + 26], [0, 1], clamp);
    return p > 0 && p < 1 ? <div key={`${start}${k}`} style={{ position: "absolute", left: 640 + p * 520, top: 520 + Math.sin(p * Math.PI) * -80, width: 40, height: 40, borderRadius: 20, background: ok ? C.green : C.red, boxShadow: `0 0 24px ${ok ? C.green : C.red}` }} /> : null;
  };
  const frozeP = interpolate(f, [freezes, freezes + 12], [0, 1], clamp);
  return (
    <AbsoluteFill>
      <Bg />
      <div style={{ position: "absolute", left: 120, top: 60 }}>
        <Appear at={2}>
          <Kicker color="#7dd3fc">KARRYR Guard · a third reactive contract</Kicker>
        </Appear>
      </div>
      <div style={{ opacity: diagOut }}>
        <Appear at={4} style={{ position: "absolute", left: 120, top: 140 }}>
          <H1 size={58}>Money may only leave with a payment behind it.</H1>
        </Appear>
        <div style={{ position: "absolute", left: 220, top: 420, width: 420, height: 300, borderRadius: 30, border: `2px solid ${frozeP > 0.5 ? "#7dd3fc" : "rgba(255,255,255,0.3)"}`, background: frozeP > 0.5 ? "rgba(125,211,252,0.12)" : "rgba(255,255,255,0.04)", fontFamily: SANS, color: "white", padding: 34 }}>
          <div style={{ fontSize: 34, fontWeight: 700 }}>Payout · dividend cash</div>
          <Appear at={ann} style={{ marginTop: 26 }}>
            <Pill color={C.green} size={24}>📣 Paid(Bob, 50) announced</Pill>
          </Appear>
          {frozeP > 0.5 && <div style={{ position: "absolute", bottom: 30, left: 34, fontSize: 54, fontWeight: 900, color: "#7dd3fc" }}>❄ FROZEN</div>}
        </div>
        <div style={{ position: "absolute", left: 1180, top: 470, fontFamily: SANS, color: "white", fontSize: 34, fontWeight: 600 }}>
          {f < leaves ? (f > ann + 10 ? <span style={{ color: C.green }}>✓ explained</span> : "") : <span style={{ color: C.red }}>✗ nothing behind it → ALARM</span>}
        </div>
        {[0, 1].map((k) => coin(ann + 10, true, k))}
        {[0, 1, 2].map((k) => coin(leaves + 4, false, k))}
        <div style={{ position: "absolute", left: 1180, top: 600, display: "flex", gap: 24, opacity: frozeP }}>
          <Chain name="Base" color="#7dd3fc" sub="❄ payouts frozen" w={300} glow={1} />
          <Chain name="Unichain" color="#7dd3fc" sub="❄ payouts frozen" w={300} glow={1} />
        </div>
        <Appear at={at(id, "moves")} style={{ position: "absolute", left: 220, top: 790 }}>
          <div style={{ fontFamily: SANS, fontSize: 36, color: "white" }}>
            Freezing moves <b>nobody's</b> funds. An automatic withdrawal could itself be triggered by an attacker.
          </div>
        </Appear>
      </div>
      {/* the live drill */}
      <Appear at={exploit - 4} style={{ position: "absolute", left: 120, top: 140 }}>
        <H1 size={50}>Live drill: a deliberately vulnerable vault on Base is drained.</H1>
      </Appear>
      <div style={{ position: "absolute", left: 120, right: 120, top: 290, display: "flex", gap: 26 }}>
        {[
          { s: "shots/x-base-exploit.png", h: 1663, u: BS_B + "0x421a73…82a07f", t: exploit, c: C.red, cap: "t = 0 · exploit · 5,000 kUSD out · 13:33:31" },
          { s: "shots/x-base-freeze.png", h: 1080, u: BS_B + "0x407e7e…abd812", t: fb, c: "#7dd3fc", cap: "+1 s · Base payouts frozen · 13:33:32" },
          { s: "shots/x-uni-freeze.png", h: 1080, u: BS_U + "0x9a1b14…a9328d", t: fu, c: "#7dd3fc", cap: "+2 s · Unichain payouts frozen · 13:33:33" },
        ].map((x) => (
          <Appear key={x.s} at={x.t} y={60}>
            <Explorer src={x.s} imgH={x.h} url={x.u} w={540} h={420} focus={{ x: 300, y: 496, w: 640, h: 40 }} zoomAt={x.t + 10} zoomTo={0.85} color={x.c} />
            <div style={{ marginTop: 14, fontFamily: SANS, fontSize: 23, fontWeight: 700, color: x.c === C.red ? C.red : "#7dd3fc" }}>{x.cap}</div>
          </Appear>
        ))}
      </div>
      <Appear at={rev} style={{ position: "absolute", left: 120, top: 860, display: "flex", alignItems: "center", gap: 30 }}>
        <div style={{ width: 760, height: 120, borderRadius: 18, overflow: "hidden", boxShadow: "0 20px 60px rgba(0,0,0,0.4)" }}>
          <Img src={staticFile("shots/guard-frozen.png")} style={{ width: 1440, transform: "translate(-160px,-200px) scale(1)", transformOrigin: "0 0" }} />
        </div>
        <Appear at={at(id, "releases")}>
          <Pill color={C.green} size={30}>✓ Issuer reviews · releases · everyone still owed</Pill>
        </Appear>
      </Appear>
    </AbsoluteFill>
  );
}

/* ======================================================================= 10 DASHBOARD */
export function Dash() {
  const f = useCurrentFrame();
  const id = "dash";
  const conn = at(id, "connect");
  const see = at(id, "see");
  const div = at(id, "every");
  const comp = at(id, "company");
  const move = at(id, "move");
  const shot = f < see ? "picker" : "connected";
  const scroll = interpolate(f, [see, div, comp, move, move + 30], [0, 120, 560, 1000, 1080], clamp);
  return (
    <AbsoluteFill>
      <Bg dark={false} />
      <div style={{ position: "absolute", left: 120, top: 70 }}>
        <Appear at={2}>
          <Kicker color={C.ink}>For holders · karryr.vercel.app/app</Kicker>
        </Appear>
        <Appear at={4}>
          <H1 color={C.ink} size={60} style={{ marginTop: 10 }}>One simple dashboard.</H1>
        </Appear>
      </div>
      <Appear at={6} y={80} style={{ position: "absolute", left: 120, top: 250 }}>
        <Browser src={shot === "picker" ? "shots/dash-empty.png" : "shots/dash-connected.png"} url={`karryr.vercel.app/app?asset=kGOOG`} w={1180} h={780} scroll={shot === "picker" ? 0 : scroll} />
      </Appear>
      <div style={{ position: "absolute", left: 1360, top: 280, display: "flex", flexDirection: "column", gap: 20 }}>
        {[
          { t: "Any wallet: MetaMask, Zerion, Rabby…", w: conn },
          { t: "Shares on both chains", w: see },
          { t: "Every dividend → its transaction", w: div },
          { t: "What the company announced", w: comp },
          { t: "Move shares across chains", w: move },
          { t: "Send dividends to another wallet", w: at(id, "redirect") },
          { t: "Auto-repay a loan", w: at(id, "auto") },
        ].map((x) => (
          <Appear key={x.t} at={x.w} x={40} y={0}>
            <div style={{ width: 440, padding: "18px 24px", borderRadius: 20, background: "white", fontFamily: SANS, fontSize: 25, fontWeight: 600, color: C.ink, boxShadow: "0 10px 30px rgba(0,0,0,0.07)", borderLeft: `6px solid ${C.green}` }}>{x.t}</div>
          </Appear>
        ))}
      </div>
    </AbsoluteFill>
  );
}

/* ======================================================================= 11 CLOSE */
export function Close() {
  const f = useCurrentFrame();
  const id = "close";
  const stats = [
    { v: "6", k: "stocks live on testnet", w: at(id, "six") },
    { v: "149", k: "contract tests passing", w: at(id, "hundred") },
    { v: "100%", k: "of claims linked to a real tx", w: at(id, "every") },
  ];
  const end = at(id, "karryr");
  const endP = useIn(end, 20);
  return (
    <AbsoluteFill>
      <Bg />
      <div style={{ position: "absolute", left: 120, right: 120, top: 150, display: "flex", gap: 30, opacity: 1 - endP }}>
        {stats.map((s) => (
          <Appear key={s.k} at={s.w} style={{ flex: 1 }}>
            <div style={{ borderRadius: 30, padding: 44, border: "2px solid rgba(255,255,255,0.15)", background: "rgba(255,255,255,0.04)", fontFamily: SANS, color: "white" }}>
              <div style={{ fontSize: 120, fontWeight: 800, color: C.green, letterSpacing: -3 }}>{s.v}</div>
              <div style={{ fontSize: 32, color: C.muted }}>{s.k}</div>
            </div>
          </Appear>
        ))}
      </div>
      <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", opacity: endP, transform: `scale(${0.92 + 0.08 * endP})` }}>
        <Logo size={170} />
        <div style={{ fontFamily: SANS, fontSize: 64, fontWeight: 700, color: "white", marginTop: 44 }}>
          Your shares. <span style={{ color: C.green }}>Paid wherever they are.</span>
        </div>
        <div style={{ fontFamily: MONO, fontSize: 30, color: C.muted, marginTop: 40 }}>karryr.vercel.app · github.com/Stella112/karryr</div>
        <div style={{ fontFamily: SANS, fontSize: 24, color: C.lasna, marginTop: 22, letterSpacing: 2 }}>BUILT ON REACTIVE NETWORK · REACTIVE OMNI BUILDATHON</div>
      </AbsoluteFill>
    </AbsoluteFill>
  );
}
