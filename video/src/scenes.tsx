import React from "react";
import { AbsoluteFill, Img, interpolate, staticFile, useCurrentFrame } from "remotion";
import { Appear, at, Bg, Box, Browser, C, Chain, clamp, Explorer, H1, Kicker, Logo, MONO, Pill, SANS, useIn } from "./ui";

const BS_B = "base-sepolia.blockscout.com/tx/";
const BS_U = "unichain-sepolia.blockscout.com/tx/";

// explorer screenshot heights and the line that proves each claim (image px, from the captured pages)
const XH = { crossrepay: 1815, reinvest: 1843, uniReserved: 1593, exdiv: 1619, hana: 1663, fay: 1707, ratelock: 1663, recover: 1619, bob: 1923 };
const HEAD: Box = { x: 275, y: 176, w: 520, h: 42 };
const TS: Box = { x: 515, y: 500, w: 680, h: 34 };
const FOCUS: Record<string, Box> = {
  crossrepay: { x: 275, y: 176, w: 400, h: 42 }, // "Burn 50 of variableDebtBasSepUSDC"
  uniReserved: { x: 515, y: 774, w: 440, h: 34 }, // 50 kUSD reserved
  reinvest: { x: 515, y: 774, w: 600, h: 210 }, // 30 kUSD → pool, 0.3014 kAAPL to Ivy, 20 kUSD to savings
  bob: { x: 275, y: 176, w: 400, h: 42 },
  fay: { x: 275, y: 176, w: 520, h: 42 }, // "Deposit of 60 kAAPL" into the vault
  hana: TS, // sold 8 s after the record date
  exdiv: TS,
  ratelock: { x: 515, y: 774, w: 600, h: 34 }, // period settled from the rate-swap position
  recover: { x: 270, y: 688, w: 720, h: 34 }, // sent by a different wallet: anyone can replay
};

const Cap = ({ c, children, dark = true }: { c: string; children: React.ReactNode; dark?: boolean }) => (
  <div style={{ marginTop: 12, fontFamily: SANS, fontSize: 21, fontWeight: 600, color: dark ? "white" : C.ink, display: "flex", alignItems: "center", gap: 10 }}>
    <span style={{ width: 12, height: 12, borderRadius: 6, background: c, flex: "none" }} />
    {children}
  </div>
);

/* ======================================================================= 1 HOOK — the holder's problem */
export function Hook() {
  const f = useCurrentFrame();
  const id = "hook";
  const places = [
    { n: "Lending pool", c: C.amber, x: 760, w: at(id, "lend") },
    { n: "Trading pool", c: C.lasna, x: 1200, w: at(id, "pool") },
    { n: "Bridge", c: C.uni, x: 1640, w: at(id, "bridge") },
  ];
  const div = at(id, "dividend");
  const not = at(id, "not");
  const liq = at(id, "liquidate");
  const stamp = useIn(liq, 12);
  const coinP = interpolate(f, [div, div + 26], [0, 1], clamp);
  return (
    <AbsoluteFill>
      <Bg />
      <div style={{ position: "absolute", left: 120, top: 90 }}>
        <Appear at={4}>
          <H1 size={70}>
            You own a tokenized stock. <span style={{ color: C.green }}>Then you use it.</span>
          </H1>
        </Appear>
      </div>
      <Appear at={6} style={{ position: "absolute", left: 120, top: 420 }}>
        <div style={{ width: 300, padding: "26px 0", textAlign: "center", borderRadius: 26, border: `2px solid ${C.green}`, background: "rgba(16,185,129,0.08)", color: "white", fontFamily: SANS, fontSize: 34, fontWeight: 700, boxShadow: `0 0 50px ${C.green}40` }}>👤 You</div>
      </Appear>
      {places.map((p) => (
        <Appear key={p.n} at={p.w} style={{ position: "absolute", left: p.x - 170, top: 420 }}>
          <div style={{ width: 340, padding: "26px 0", textAlign: "center", borderRadius: 26, border: `2px solid ${p.c}`, background: "rgba(255,255,255,0.04)", color: "white", fontFamily: SANS, fontSize: 32, fontWeight: 700, boxShadow: `0 0 40px ${p.c}40` }}>{p.n}</div>
        </Appear>
      ))}
      {/* your share token travels into the contracts */}
      {places.map((p, i) => {
        const q = interpolate(f, [p.w, p.w + 14], [0, 1], clamp);
        return q > 0 && q < 1 ? <div key={p.n} style={{ position: "absolute", left: interpolate(q, [0, 1], [270, p.x]) - 22, top: 380 - Math.sin(q * Math.PI) * 70, width: 44, height: 44, borderRadius: 22, background: "white", boxShadow: "0 0 24px white" }} /> : null;
      })}
      {/* …and the dividend follows the token, not you */}
      {f >= div && (
        <div style={{ position: "absolute", left: interpolate(coinP, [0, 1], [270, 1200]) - 46, top: 330 - Math.sin(coinP * Math.PI) * 90, width: 92, height: 92, borderRadius: 46, background: C.green, boxShadow: `0 0 50px ${C.green}`, display: "flex", alignItems: "center", justifyContent: "center", fontFamily: SANS, fontWeight: 800, fontSize: 40, color: "white" }}>$</div>
      )}
      <Appear at={div + 8} style={{ position: "absolute", left: 120, top: 640 }}>
        <div style={{ fontFamily: SANS, fontSize: 46, fontWeight: 700, color: "white" }}>
          Your dividend goes to the contract holding your shares. <span style={{ color: C.red, opacity: f >= not ? 1 : 0 }}>Not you.</span>
        </div>
      </Appear>
      <Appear at={at(id, "split")} style={{ position: "absolute", left: 120, top: 760 }}>
        <Pill color={C.amber} size={32}>Split day: 1 share becomes 10, a lender sees “-90%”</Pill>
      </Appear>
      <div style={{ position: "absolute", left: 760 - 230, top: 300, opacity: Math.min(stamp, 1), transform: `rotate(-8deg) scale(${2 - Math.min(stamp, 1)})` }}>
        <div style={{ padding: "14px 30px", border: `6px solid ${C.red}`, borderRadius: 14, color: C.red, fontFamily: SANS, fontWeight: 900, fontSize: 64, letterSpacing: 4, background: "rgba(11,13,18,0.9)" }}>LIQUIDATED</div>
      </div>
    </AbsoluteFill>
  );
}

/* ======================================================================= 2 SOLUTION — set it and forget it */
export function Solution() {
  const f = useCurrentFrame();
  const id = "solution";
  const tell = at(id, "tell");
  const lift = useIn(tell, 20);
  const logoUp = interpolate(lift, [0, 1], [0, -200]);
  const opts = [
    { t: "Repay my loan", e: "🏦", w: at(id, "repay") },
    { t: "Reinvest", e: "📈", w: at(id, "reinvest") },
    { t: "Save", e: "🏛️", w: at(id, "save") },
    { t: "Send to my cold wallet", e: "🧊", w: at(id, "cold") },
  ];
  const every = at(id, "every");
  const works = at(id, "works");
  return (
    <AbsoluteFill>
      <Bg dark={false} />
      <AbsoluteFill style={{ alignItems: "center", paddingTop: 250, transform: `translateY(${logoUp}px)`, opacity: 1 - 0.0 * lift }}>
        <Appear at={3} scale={0.6}>
          <Logo size={lift > 0.5 ? 100 : 150} dark={false} />
        </Appear>
        <Appear at={at(id, "set")}>
          <div style={{ fontFamily: SANS, fontSize: 58, fontWeight: 800, color: C.ink, marginTop: 26, letterSpacing: -1.5 }}>
            Set it <span style={{ color: C.green }}>and forget it</span>, for your shares.
          </div>
        </Appear>
      </AbsoluteFill>
      <Appear at={tell} y={60} style={{ position: "absolute", left: 120, top: 330 }}>
        <div style={{ width: 800, borderRadius: 30, padding: 38, background: "white", boxShadow: "0 30px 80px rgba(0,0,0,0.10)", fontFamily: SANS, color: C.ink }}>
          <div style={{ fontSize: 22, fontWeight: 800, letterSpacing: 2.5, color: C.green }}>YOUR STANDING INSTRUCTION · SET ONCE</div>
          <div style={{ fontSize: 28, opacity: 0.6, marginTop: 8 }}>When a dividend arrives, on any chain:</div>
          <div style={{ display: "flex", flexDirection: "column", gap: 14, marginTop: 22 }}>
            {opts.map((o) => {
              const p = interpolate(f, [o.w, o.w + 8], [0, 1], clamp);
              return (
                <div key={o.t} style={{ display: "flex", alignItems: "center", gap: 18, padding: "14px 22px", borderRadius: 18, border: `2px solid ${p > 0.5 ? C.green : "rgba(0,0,0,0.08)"}`, background: p > 0.5 ? C.greenSoft : "#fafaf7", opacity: 0.35 + 0.65 * p, transform: `translateX(${(1 - p) * 20}px)` }}>
                  <div style={{ fontSize: 32 }}>{o.e}</div>
                  <div style={{ fontSize: 32, fontWeight: 700 }}>{o.t}</div>
                  <div style={{ marginLeft: "auto", fontSize: 30, color: C.green, opacity: p }}>✓</div>
                </div>
              );
            })}
          </div>
        </div>
      </Appear>
      <div style={{ position: "absolute", left: 1000, top: 350, width: 800 }}>
        <Appear at={every}>
          <div style={{ fontFamily: SANS, fontSize: 24, fontWeight: 800, letterSpacing: 2.5, color: C.ink, opacity: 0.55 }}>THEN, EVERY PAYDAY · ON EVERY CHAIN</div>
        </Appear>
        <div style={{ display: "flex", flexDirection: "column", gap: 14, marginTop: 18 }}>
          {["Payday 1 · Base", "Payday 1 · Unichain", "Payday 2 · Base", "Payday 2 · Unichain"].map((d, i) => {
            const t = works + i * 8;
            const p = interpolate(f, [t, t + 8], [0, 1], clamp);
            return (
              <div key={d} style={{ display: "flex", alignItems: "center", gap: 18, padding: "16px 24px", borderRadius: 18, background: C.ink, color: "white", fontFamily: SANS, opacity: p, transform: `translateY(${(1 - p) * 20}px)` }}>
                <div style={{ fontSize: 24, fontWeight: 700, width: 250 }}>{d}</div>
                <div style={{ fontSize: 22, opacity: 0.7 }}>what you're owed → your instruction</div>
                <div style={{ marginLeft: "auto", color: C.green, fontSize: 28 }}>✓</div>
              </div>
            );
          })}
        </div>
        <div style={{ display: "flex", gap: 16, marginTop: 26 }}>
          <Appear at={at(id, "servers")}>
            <Pill color={C.green} dark={false} size={28}>✓ No servers</Pill>
          </Appear>
          <Appear at={at(id, "buttons")}>
            <Pill color={C.green} dark={false} size={28}>✓ No buttons</Pill>
          </Appear>
        </div>
      </div>
    </AbsoluteFill>
  );
}

/* ======================================================================= 3 AUTO — the track, live */
export function Auto() {
  const f = useCurrentFrame();
  const id = "auto";
  const bob = at(id, "bob");
  const landed = at(id, "landed");
  const repaid = at(id, "repaid");
  const never = at(id, "never");
  const ivy = at(id, "ivy");
  const setOnce = at(id, "set", 1);
  const p = interpolate(f, [landed + 6, repaid + 6], [0, 1], clamp);
  const bobOut = interpolate(f, [ivy - 8, ivy + 4], [1, 0], clamp);
  const ivyIn = useIn(ivy, 20);
  const ivyOut = interpolate(f, [setOnce - 6, setOnce + 6], [1, 0.15], clamp);
  return (
    <AbsoluteFill>
      <Bg />
      <div style={{ position: "absolute", left: 120, top: 60, opacity: bobOut }}>
        <Appear at={2}>
          <Kicker>Set it and forget it · live on testnet</Kicker>
        </Appear>
        <Appear at={bob}>
          <H1 size={58} style={{ marginTop: 10 }}>
            Bob set one instruction: <span style={{ color: C.green }}>“repay my Aave loan.”</span>
          </H1>
        </Appear>
      </div>
      <div style={{ opacity: bobOut }}>
        <div style={{ position: "absolute", left: 120, top: 250 }}>
          <Chain name="Unichain" color={C.uni} sub="Bob's dividend lands · 50 kUSD" w={470} glow={interpolate(f, [landed, landed + 10, repaid], [0, 1, 0.2], clamp)} />
        </div>
        <div style={{ position: "absolute", left: 1330, top: 250 }}>
          <Chain name="Base" color={C.base} sub="Aave debt repaid · 50 USDC" w={470} glow={interpolate(f, [repaid, repaid + 10], [0, 1], clamp)} />
        </div>
        <div style={{ position: "absolute", left: 600, top: 312, width: 720, height: 6, borderRadius: 3, background: "rgba(255,255,255,0.12)" }} />
        {p > 0 && p < 1 && <div style={{ position: "absolute", left: 600 + p * 680, top: 295, width: 40, height: 40, borderRadius: 20, background: C.green, boxShadow: `0 0 30px ${C.green}` }} />}
        <Appear at={repaid} style={{ position: "absolute", left: 760, top: 230 }}>
          <div style={{ fontFamily: SANS, fontSize: 32, fontWeight: 800, color: C.green, textAlign: "center", width: 400 }}>+1 second · via Reactive</div>
        </Appear>
        <div style={{ position: "absolute", left: 120, right: 120, top: 420, display: "flex", gap: 40 }}>
          <Appear at={landed + 4} y={60}>
            <Explorer src="shots/x-uni-reserved.png" imgH={XH.uniReserved} url={BS_U + "0x7634f6b0ff74880d4bdb3fa8f0e374a746db926c50287c2092366d91e0c5c3b4"} w={820} h={420} focus={FOCUS.uniReserved} zoomAt={landed + 22} zoomTo={0.7} color={C.uni} />
            <Cap c={C.uni}>Unichain · 50 kUSD reserved for Bob's instruction · 15:59:34</Cap>
          </Appear>
          <Appear at={repaid + 4} y={60}>
            <Explorer src="shots/x-base-crossrepay.png" imgH={XH.crossrepay} url={BS_B + "0xa60d58a8d5e1fcc6549f2c95c0c6f35cf7c6e48719f72395ea95d3735520a20f"} w={820} h={420} focus={FOCUS.crossrepay} zoomAt={repaid + 20} zoomTo={0.75} color={C.base} />
            <Cap c={C.base}>Base · Aave debt token burned: loan repaid · 15:59:35</Cap>
          </Appear>
        </div>
        <Appear at={never} style={{ position: "absolute", left: 120, top: 960 - 40 }}>
          <Pill color={C.green} size={28}>✍️ Bob signed nothing. Reactive Network ran every step.</Pill>
        </Appear>
      </div>
      {/* Ivy */}
      <div style={{ position: "absolute", left: 120, right: 120, top: 70, opacity: Math.min(ivyIn, 1) * ivyOut, transform: `translateY(${(1 - Math.min(ivyIn, 1)) * 60}px)` }}>
        <Kicker>Set it and forget it · live on testnet</Kicker>
        <H1 size={58} style={{ marginTop: 10 }}>
          Ivy chose <span style={{ color: C.green }}>reinvest + save.</span>
        </H1>
        <div style={{ display: "flex", gap: 34, marginTop: 40, alignItems: "flex-start" }}>
          <div style={{ display: "flex", flexDirection: "column", gap: 20, width: 520, flex: "none" }}>
            <Big at={at(id, "thirty")} c={C.green} v="30 kUSD" k="reinvested → 0.30 kAAPL bought" />
            <Big at={at(id, "twenty")} c={C.lasna} v="20 kUSD" k="sent to her savings wallet" />
          </div>
          <Appear at={ivy + 8} y={40}>
            <Explorer src="shots/x-base-reinvest.png" imgH={XH.reinvest} url={BS_B + "0xce64304e41c3ba8916dab9bad6ac269bbe08881df083fe9ae2e44551232b526d"} w={1100} h={540} focus={FOCUS.reinvest} zoomAt={ivy + 26} zoomTo={0.62} />
            <Cap c={C.base}>Base · Ivy's payday: both instructions in one transaction</Cap>
          </Appear>
        </div>
      </div>
      <Appear at={setOnce} style={{ position: "absolute", left: 0, right: 0, top: 440, textAlign: "center" }}>
        <H1 size={100}>
          Set once. <span style={{ color: C.green }}>Runs every payday.</span>
        </H1>
      </Appear>
    </AbsoluteFill>
  );
}
const Big = ({ at: t, c, v, k }: { at: number; c: string; v: string; k: string }) => (
  <Appear at={t} x={-40} y={0}>
    <div style={{ borderRadius: 26, padding: "24px 30px", border: `2px solid ${c}`, background: `${c}14`, boxShadow: `0 0 50px ${c}30`, fontFamily: SANS, color: "white" }}>
      <div style={{ fontSize: 62, fontWeight: 800, color: c }}>{v}</div>
      <div style={{ fontSize: 26, color: C.muted }}>{k}</div>
    </div>
  </Appear>
);

/* ======================================================================= 4 ALICE — the right owner */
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
          <Kicker>It always finds the real owner · live on testnet</Kicker>
          <H1 size={64} style={{ marginTop: 10 }}>Alice is mid-bridge on the record date.</H1>
        </div>
        <div style={{ position: "absolute", left: 140, top: 300 }}>
          <Chain name="Base" color={C.base} sub="Alice sends 100 shares" w={360} glow={interpolate(f, [moved, moved + 20], [0, 1], clamp) * (1 - travel)} />
        </div>
        <div style={{ position: "absolute", left: 1420, top: 300 }}>
          <Chain name="Unichain" color={C.uni} sub="arrives after the cut" w={360} glow={travel > 0.97 ? 1 : 0} />
        </div>
        <div style={{ position: "absolute", left: 520, top: 372, width: 880, height: 6, borderRadius: 3, background: "rgba(255,255,255,0.12)" }} />
        <div style={{ position: "absolute", left: 520 + travel * 840, top: 340, width: 70, height: 70, borderRadius: 35, background: "white", boxShadow: "0 0 40px white", display: "flex", alignItems: "center", justifyContent: "center", fontFamily: SANS, fontWeight: 800, fontSize: 22, color: C.ink, opacity: f >= moved ? 1 : 0 }}>100</div>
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
        <Explorer src="shots/x-uni-alice-paid.png" imgH={1629} url={BS_U + "0x9e4e97a5e7bc607f493d8b71a30b5a3bd8fa63591282eb545ca8892b4fe12008"} w={1600} h={800} focus={{ x: 515, y: 808, w: 430, h: 40 }} zoomAt={real + 12} zoomTo={0.55} />
      </div>
      <Appear at={real + 26} style={{ position: "absolute", left: 160, top: 900 }}>
        <Pill color={C.uni} size={26}>Unichain Sepolia · real transaction 0x9e4e97a5…e12008 · 50 kUSD → Alice</Pill>
      </Appear>
    </AbsoluteFill>
  );
}

/* ======================================================================= 5 DEFI — keep the dividend while your shares work */
export function Defi() {
  const f = useCurrentFrame();
  const id = "defi";
  const bob = at(id, "bob");
  const fay = at(id, "fay");
  const hana = at(id, "hana");
  const buyer = at(id, "buyer");
  const active = f >= hana ? 2 : f >= fay ? 1 : f >= bob ? 0 : -1;
  const rows = [
    { n: "Bob", where: "shares posted as loan collateral", a: "Bob", av: "paid", b: "Lending pool", bv: "0", w: bob, shot: "shots/x-base-bob-paid.png", h: XH.bob, u: BS_B + "0xaa4459326a3624c0bddb35b4e6a89b7dfcb8fc44f2c172b1d8751053951a67e2", fo: FOCUS.bob, cap: "Base · Bob's payout: KARRYR pays Bob, not the pool" },
    { n: "Fay", where: "shares deposited in a vault", a: "Fay", av: "20 kUSD", b: "Vault contract", bv: "0", w: fay, shot: "shots/x-base-fay-vault.png", h: XH.fay, u: BS_B + "0xb604776e0feb45a1ee5469db7800fa3168402cd74b9b9d4feeeb27c014386776", fo: FOCUS.fay, cap: "Base · Fay's deposit: 60 kAAPL into the vault" },
    { n: "Hana", where: "sold 8 s after the record date", a: "Hana", av: "25 kUSD", b: "Buyer", bv: "0", w: hana, shot: "shots/x-base-hana-sell.png", h: XH.hana, u: BS_B + "0xa58483d03c4d6bfb70d0e52b5c0e3225a0c9c4527dc106c577abb86e37bdea14", fo: FOCUS.hana, cap: "Base · Hana's sale, after the record date" },
  ];
  return (
    <AbsoluteFill>
      <Bg dark={false} />
      <div style={{ position: "absolute", left: 120, top: 70 }}>
        <Appear at={2}>
          <Kicker color={C.ink}>For DeFi users · live on testnet</Kicker>
        </Appear>
        <Appear at={4}>
          <H1 color={C.ink} size={60} style={{ marginTop: 10 }}>
            Put your shares to work. <span style={{ color: C.green }}>Keep the dividend.</span>
          </H1>
        </Appear>
      </div>
      <div style={{ position: "absolute", left: 120, top: 260, width: 760, display: "flex", flexDirection: "column", gap: 22 }}>
        {rows.map((r, i) => {
          const on = i === active;
          return (
            <Appear key={r.n} at={r.w} x={-50} y={0}>
              <div style={{ borderRadius: 26, padding: "24px 30px", background: on ? C.ink : "white", color: on ? "white" : C.ink, boxShadow: on ? `0 30px 80px rgba(0,0,0,0.25), 0 0 0 3px ${C.green}` : "0 10px 30px rgba(0,0,0,0.06)", fontFamily: SANS }}>
                <div style={{ display: "flex", alignItems: "center", gap: 14 }}>
                  <div style={{ width: 46, height: 46, borderRadius: 23, background: on ? "white" : C.ink, color: on ? C.ink : "white", display: "flex", alignItems: "center", justifyContent: "center", fontWeight: 800, fontSize: 22 }}>{r.n[0]}</div>
                  <div style={{ fontSize: 34, fontWeight: 700 }}>{r.n}</div>
                  <div style={{ fontSize: 23, opacity: 0.6, marginLeft: 6 }}>{r.where}</div>
                </div>
                <div style={{ display: "flex", gap: 34, marginTop: 14, fontSize: 30, fontWeight: 700 }}>
                  <div>
                    {r.a} <span style={{ color: C.green }}>{r.av} ✓</span>
                  </div>
                  <div style={{ opacity: 0.8 }}>
                    {r.b} <span style={{ color: C.red }}>{r.bv}</span>
                  </div>
                </div>
              </div>
            </Appear>
          );
        })}
      </div>
      {rows.map((r, i) => (
        <div key={r.shot} style={{ position: "absolute", left: 940, top: 260, opacity: active === i ? 1 : 0 }}>
          <Explorer src={r.shot} imgH={r.h} url={r.u} w={860} h={560} focus={r.fo} zoomAt={r.w + 14} zoomTo={0.8} />
          <Cap c={C.base} dark={false}>
            {r.cap}
          </Cap>
        </div>
      ))}
      <Appear at={buyer} style={{ position: "absolute", left: 120, top: 920 }}>
        <Pill color={C.ink} dark={false} size={26}>Paid from the record-date books · nobody claimed anything</Pill>
      </Appear>
    </AbsoluteFill>
  );
}

/* ======================================================================= 6 SPLIT + POOLS */
export function Split() {
  const f = useCurrentFrame();
  const id = "split";
  const naive = at(id, "naive");
  const paused = at(id, "pauses");
  const rescaled = at(id, "rescales");
  const resumed = at(id, "resumes");
  const safe = at(id, "safe");
  const pools = at(id, "pools");
  const steps = [
    { t: "Pause", w: paused },
    { t: "Rescale loans & prices", w: rescaled },
    { t: "Resume together", w: resumed },
  ];
  const price = interpolate(f, [naive - 10, naive + 25], [100, 10], clamp);
  const out = interpolate(f, [pools - 8, pools + 4], [1, 0], clamp);
  const poolIn = useIn(pools, 20);
  return (
    <AbsoluteFill>
      <Bg />
      <div style={{ opacity: out }}>
        <div style={{ position: "absolute", left: 120, top: 70 }}>
          <Appear at={2}>
            <Kicker color={C.amber}>Borrowing through a 10-for-1 split</Kicker>
          </Appear>
          <Appear at={6}>
            <H1 size={64} style={{ marginTop: 10 }}>
              1 share → <span style={{ color: C.amber }}>10 shares.</span> Same value.
            </H1>
          </Appear>
        </div>
        <Appear at={naive - 4} style={{ position: "absolute", left: 120, top: 300 }}>
          <div style={{ width: 800, height: 600, borderRadius: 30, padding: 36, background: "rgba(244,63,94,0.06)", border: `2px solid ${C.red}66`, fontFamily: SANS, color: "white", position: "relative", overflow: "hidden" }}>
            <div style={{ fontSize: 30, fontWeight: 700 }}>A naive lending market</div>
            <div style={{ fontSize: 22, color: C.muted, marginTop: 6 }}>sees the price, not the split</div>
            <div style={{ fontSize: 26, marginTop: 40, color: C.muted }}>price per share</div>
            <div style={{ fontSize: 96, fontWeight: 800, color: price < 50 ? C.red : "white" }}>${price.toFixed(0)}</div>
            <div style={{ fontSize: 26, color: C.muted }}>“collateral lost 90%”</div>
            <div style={{ position: "absolute", left: 36, bottom: 36, opacity: interpolate(f, [naive + 20, naive + 30], [0, 1], clamp) }}>
              <div style={{ display: "inline-block", padding: "10px 24px", border: `5px solid ${C.red}`, borderRadius: 12, color: C.red, fontWeight: 900, fontSize: 48, transform: "rotate(-6deg)", background: "rgba(11,13,18,0.85)" }}>CHIDI LIQUIDATED</div>
            </div>
            <div style={{ position: "absolute", right: 30, top: 150, width: 380, opacity: interpolate(f, [naive + 30, naive + 40], [0, 1], clamp) }}>
              <Explorer src="shots/x-base-naive-liq.png" url={BS_B + "0xd75c5121…ba0950"} w={380} h={230} />
            </div>
          </div>
        </Appear>
        <Appear at={paused - 6} style={{ position: "absolute", left: 1000, top: 300 }}>
          <div style={{ width: 800, height: 600, borderRadius: 30, padding: 36, background: "rgba(16,185,129,0.07)", border: `2px solid ${C.green}88`, fontFamily: SANS, color: "white" }}>
            <div style={{ fontSize: 30, fontWeight: 700 }}>KARRYR, on both chains</div>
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
              <div style={{ fontSize: 56, fontWeight: 800, color: C.green }}>Chidi: safe ✓</div>
              <div style={{ fontSize: 22, color: C.muted }}>KARRYR's market: liquidate(Chidi) reverts Healthy()</div>
            </Appear>
          </div>
        </Appear>
      </div>
      {/* pools reprice on dividend day */}
      <div style={{ position: "absolute", left: 120, right: 120, top: 80, opacity: Math.min(poolIn, 1), transform: `translateY(${(1 - Math.min(poolIn, 1)) * 60}px)` }}>
        <Kicker color={C.amber}>Fair trading on dividend day</Kicker>
        <H1 size={60} style={{ marginTop: 10 }}>
          Pools reprice at the record date. <span style={{ color: C.green }}>Nobody trades against you.</span>
        </H1>
        <div style={{ display: "flex", gap: 40, marginTop: 50, alignItems: "flex-start" }}>
          <div style={{ width: 560, flex: "none", borderRadius: 28, padding: 36, border: `2px solid ${C.amber}`, background: "rgba(245,158,11,0.08)", fontFamily: SANS, color: "white" }}>
            <div style={{ fontSize: 26, color: C.muted }}>KARRYR pool price per share</div>
            <div style={{ fontSize: 80, fontWeight: 800, marginTop: 8 }}>
              {interpolate(f, [pools + 14, pools + 40], [100, 99.5], clamp).toFixed(2)} <span style={{ fontSize: 36, color: C.muted }}>kUSD</span>
            </div>
            <div style={{ fontSize: 26, color: C.muted, marginTop: 6 }}>− 0.50 dividend, removed at the record date</div>
          </div>
          <Appear at={pools + 6} y={40}>
            <Explorer src="shots/x-base-exdiv.png" imgH={XH.exdiv} url={BS_B + "0xc9fcff378d06a39b4eb2e159d12e1ef93a0df414aeaf309725ba335f7c0be6d9"} w={1080} h={500} focus={FOCUS.exdiv} zoomAt={pools + 24} zoomTo={0.7} color={C.amber} />
            <Cap c={C.base}>Base · Reactive callback: pool marked ex-dividend · 13:24:48</Cap>
          </Appear>
        </div>
      </div>
    </AbsoluteFill>
  );
}
const Mini = ({ c, on, children }: { c: string; on: boolean; children: React.ReactNode }) => (
  <div style={{ padding: "6px 14px", borderRadius: 999, fontSize: 18, fontWeight: 600, border: `2px solid ${c}`, background: on ? `${c}55` : "transparent", color: "white" }}>{children}</div>
);

/* ======================================================================= 7 GUARD — safe to forget */
export function Guard() {
  const f = useCurrentFrame();
  const id = "guard";
  const ann = 24;
  const leaves = at(id, "leaves");
  const freezes = at(id, "freezes");
  const exploit = at(id, "exploit");
  const fb = at(id, "frozen", 0);
  const fu = at(id, "frozen", 1);
  const nobody = at(id, "nobody");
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
          <Kicker color="#7dd3fc">Safe to forget · KARRYR Guard</Kicker>
        </Appear>
      </div>
      <div style={{ opacity: diagOut }}>
        <Appear at={4} style={{ position: "absolute", left: 120, top: 140 }}>
          <H1 size={58}>It guards itself: money may only leave with a payment behind it.</H1>
        </Appear>
        <div style={{ position: "absolute", left: 220, top: 420, width: 420, height: 300, borderRadius: 30, border: `2px solid ${frozeP > 0.5 ? "#7dd3fc" : "rgba(255,255,255,0.3)"}`, background: frozeP > 0.5 ? "rgba(125,211,252,0.12)" : "rgba(255,255,255,0.04)", fontFamily: SANS, color: "white", padding: 34 }}>
          <div style={{ fontSize: 34, fontWeight: 700 }}>Dividend cash</div>
          <Appear at={ann} style={{ marginTop: 26 }}>
            <Pill color={C.green} size={24}>📣 Paid(Bob, 50) announced</Pill>
          </Appear>
          {frozeP > 0.5 && <div style={{ position: "absolute", bottom: 30, left: 34, fontSize: 54, fontWeight: 900, color: "#7dd3fc" }}>❄ FROZEN</div>}
        </div>
        <div style={{ position: "absolute", left: 1180, top: 470, fontFamily: SANS, color: "white", fontSize: 34, fontWeight: 600 }}>
          {f < leaves ? f > ann + 20 ? <span style={{ color: C.green }}>✓ explained by a payment</span> : "" : <span style={{ color: C.red }}>✗ nothing behind it → ALARM</span>}
        </div>
        {[0, 1].map((k) => coin(ann + 14, true, k))}
        {[0, 1, 2].map((k) => coin(leaves + 4, false, k))}
        <div style={{ position: "absolute", left: 1180, top: 600, display: "flex", gap: 24, opacity: frozeP }}>
          <Chain name="Base" color="#7dd3fc" sub="❄ payouts frozen" w={300} glow={1} />
          <Chain name="Unichain" color="#7dd3fc" sub="❄ payouts frozen" w={300} glow={1} />
        </div>
      </div>
      <Appear at={exploit - 4} style={{ position: "absolute", left: 120, top: 140 }}>
        <H1 size={50}>Live drill: a deliberately vulnerable vault on Base is drained.</H1>
      </Appear>
      <div style={{ position: "absolute", left: 120, right: 120, top: 290, display: "flex", gap: 26 }}>
        {[
          { s: "shots/x-base-exploit.png", h: 1663, u: BS_B + "0x421a7375…82a07f", t: exploit, c: C.red, cap: "t = 0 · exploit · 5,000 kUSD out · 13:33:31" },
          { s: "shots/x-base-freeze.png", h: 1080, u: BS_B + "0x407e7e72…abd812", t: fb, c: "#7dd3fc", cap: "+1 s · Base payouts frozen · 13:33:32" },
          { s: "shots/x-uni-freeze.png", h: 1080, u: BS_U + "0x9a1b14fe…a9328d", t: fu, c: "#7dd3fc", cap: "+2 s · Unichain payouts frozen · 13:33:33" },
        ].map((x) => (
          <Appear key={x.s} at={x.t} y={60}>
            <Explorer src={x.s} imgH={x.h} url={x.u} w={540} h={420} focus={{ x: 300, y: 496, w: 640, h: 40 }} zoomAt={x.t + 10} zoomTo={0.85} color={x.c} />
            <div style={{ marginTop: 14, fontFamily: SANS, fontSize: 23, fontWeight: 700, color: x.c === C.red ? C.red : "#7dd3fc" }}>{x.cap}</div>
          </Appear>
        ))}
      </div>
      <Appear at={nobody} style={{ position: "absolute", left: 120, top: 860, display: "flex", alignItems: "center", gap: 30 }}>
        <div style={{ width: 760, height: 120, borderRadius: 18, overflow: "hidden", boxShadow: "0 20px 60px rgba(0,0,0,0.4)" }}>
          <Img src={staticFile("shots/guard-frozen.png")} style={{ width: 1440, transform: "translate(-160px,-200px)", transformOrigin: "0 0" }} />
        </div>
        <Pill color={C.green} size={28}>✓ Nobody's funds moved · issuer releases after review</Pill>
      </Appear>
    </AbsoluteFill>
  );
}

/* ======================================================================= 8 HOW — nobody keeps it running */
export function How() {
  const f = useCurrentFrame();
  const id = "how";
  const burn = at(id, "burn");
  const reacts = at(id, "lasna");
  const minted = at(id, "mint");
  const cron = at(id, "cron");
  const four = at(id, "four");
  const zero = at(id, "zero");
  const p1 = interpolate(f, [burn + 6, reacts], [0, 1], clamp);
  const p2 = interpolate(f, [reacts + 14, minted], [0, 1], clamp);
  const diagOut = interpolate(f, [cron - 8, cron + 6], [1, 0], clamp);
  const sB = useIn(burn + 4, 20);
  const sL = useIn(reacts, 20);
  const sU = useIn(minted, 20);
  const packet = (x: number, y: number, color: string, show: boolean) => (show ? <div style={{ position: "absolute", left: x - 14, top: y - 14, width: 28, height: 28, borderRadius: 14, background: color, boxShadow: `0 0 30px ${color}, 0 0 60px ${color}` }} /> : null);
  return (
    <AbsoluteFill>
      <Bg />
      <div style={{ position: "absolute", left: 120, top: 56 }}>
        <Appear at={2}>
          <Kicker color={C.lasna}>Nobody keeps it running · Reactive Network</Kicker>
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
          <div style={{ opacity: Math.min(sB, 1), transform: `translateY(${(1 - Math.min(sB, 1)) * 60}px)` }}>
            <Explorer src="shots/x-base-burn.png" url={BS_B + "0xe34f3f76…ef59b5"} w={540} h={330} focus={{ x: 275, y: 176, w: 330, h: 42 }} zoomAt={burn + 26} zoomTo={0.75} />
            <Cap c={C.base}>Base · Burn 100 · 21:44:30</Cap>
          </div>
          <div style={{ opacity: Math.min(sL, 1), transform: `translateY(${(1 - Math.min(sL, 1)) * 60}px)` }}>
            <Explorer src="shots/x-lasna-mintreq.png" imgH={3270} url={"lasna.reactscan.net/tx/0x94052bc0…d3495b"} w={540} h={330} focus={{ x: 230, y: 752, w: 1090, h: 70 }} zoomAt={reacts + 22} zoomTo={0.92} color={C.lasna} />
            <Cap c={C.lasna}>Lasna · reaction → callback CONFIRMED</Cap>
          </div>
          <div style={{ opacity: Math.min(sU, 1), transform: `translateY(${(1 - Math.min(sU, 1)) * 60}px)` }}>
            <Explorer src="shots/x-uni-mint.png" url={BS_U + "0x0ae34a92…460861"} w={540} h={330} focus={{ x: 275, y: 176, w: 330, h: 42 }} zoomAt={minted + 20} zoomTo={0.75} color={C.uni} />
            <Cap c={C.uni}>Unichain · Mint 100 · 21:45:04</Cap>
          </div>
        </div>
        <Appear at={minted + 16} style={{ position: "absolute", left: 120, top: 980 }}>
          <div style={{ fontFamily: SANS, fontSize: 22, color: C.muted }}>Measured over 25 transfers: reaction 0–1 s, callback to mint ≈ 3 s, end to end ≈ 38 s including a deliberate 30 s safety delay.</div>
        </Appear>
      </div>
      <div style={{ position: "absolute", left: 120, right: 120, top: 270, display: "flex", gap: 26, opacity: interpolate(f, [cron, cron + 10], [0, 1], clamp) }}>
        {[
          { t: "KarryrRegister", b: "The books on every chain. Cron wakes it for record dates and paydays.", c: C.lasna, w: cron },
          { t: "KarryrWatchdog", b: "Re-sends any instruction not confirmed in 90 s, with more gas.", c: C.amber, w: at(id, "watchdog") },
          { t: "MandateAgent", b: "Runs your standing instructions: a Unichain dividend repays a Base loan.", c: C.green, w: four },
          { t: "KarryrGuard", b: "Watches the dividend money on every chain. Freezes on a drain.", c: "#7dd3fc", w: four + 6 },
        ].map((x) => (
          <Appear key={x.t} at={x.w} style={{ flex: 1 }}>
            <div style={{ height: 320, borderRadius: 28, padding: 30, border: `2px solid ${x.c}`, background: "rgba(255,255,255,0.04)", boxShadow: `0 0 50px ${x.c}33`, fontFamily: SANS, color: "white" }}>
              <div style={{ fontSize: 22, color: x.c, fontWeight: 700, letterSpacing: 2 }}>REACTIVE CONTRACT</div>
              <div style={{ fontSize: 36, fontWeight: 800, marginTop: 12 }}>{x.t}</div>
              <div style={{ fontSize: 24, color: C.muted, marginTop: 14, lineHeight: 1.35 }}>{x.b}</div>
            </div>
          </Appear>
        ))}
      </div>
      <Appear at={zero} style={{ position: "absolute", left: 0, right: 0, top: 660, textAlign: "center" }}>
        <H1 size={104}>
          4 reactive contracts. <span style={{ color: C.green }}>0 servers.</span>
        </H1>
        <div style={{ fontFamily: MONO, fontSize: 26, color: C.muted, marginTop: 26 }}>books: Base + Unichain + in flight = total issued · checked before every payout</div>
      </Appear>
    </AbsoluteFill>
  );
}

/* ======================================================================= 9 DASHBOARD */
export function Dash() {
  const f = useCurrentFrame();
  const id = "dash";
  const conn = at(id, "connect");
  const see = at(id, "see");
  const div = at(id, "every");
  const move = at(id, "move");
  const stuck = at(id, "stuck");
  const shot = f < see ? "picker" : "connected";
  const scroll = interpolate(f, [see, div, move, move + 40], [0, 120, 900, 1080], clamp);
  const recIn = useIn(stuck, 20);
  return (
    <AbsoluteFill>
      <Bg dark={false} />
      <div style={{ position: "absolute", left: 120, top: 70 }}>
        <Appear at={2}>
          <Kicker color={C.ink}>Set it up once · karryr.vercel.app/app</Kicker>
        </Appear>
        <Appear at={4}>
          <H1 color={C.ink} size={60} style={{ marginTop: 10 }}>One simple dashboard.</H1>
        </Appear>
      </div>
      <Appear at={6} y={80} style={{ position: "absolute", left: 120, top: 250 }}>
        <Browser src={shot === "picker" ? "shots/dash-empty.png" : "shots/dash-connected.png"} url={`karryr.vercel.app/app?asset=kGOOG`} w={1180} h={720} scroll={shot === "picker" ? 0 : scroll} />
      </Appear>
      <div style={{ position: "absolute", left: 1360, top: 260, display: "flex", flexDirection: "column", gap: 18 }}>
        {[
          { t: "Any wallet: MetaMask, Zerion, Rabby…", w: conn },
          { t: "Your shares on both chains", w: see },
          { t: "Every dividend → its transaction", w: div },
          { t: "Move shares across chains", w: move },
          { t: "Send dividends to another wallet", w: at(id, "redirect") },
          { t: "Auto-repay a loan", w: at(id, "auto") },
        ].map((x) => (
          <Appear key={x.t} at={x.w} x={40} y={0}>
            <div style={{ width: 440, padding: "16px 24px", borderRadius: 20, background: "white", fontFamily: SANS, fontSize: 25, fontWeight: 600, color: C.ink, boxShadow: "0 10px 30px rgba(0,0,0,0.07)", borderLeft: `6px solid ${C.green}` }}>{x.t}</div>
          </Appear>
        ))}
      </div>
      {/* anyone can recover */}
      <div style={{ position: "absolute", left: 160, top: 480, opacity: Math.min(recIn, 1), transform: `translateY(${(1 - Math.min(recIn, 1)) * 80}px)` }}>
        <Explorer src="shots/x-base-recover.png" imgH={XH.recover} url={BS_B + "0x1ffff1546113ebbe02c807bee9f5e0ec8937807c78f4e9a226e9d3432a5f3399"} w={1100} h={380} focus={FOCUS.recover} zoomAt={stuck + 18} zoomTo={0.7} />
        <Cap c={C.base} dark={false}>
          Base · a missed transfer replayed by a different wallet: anyone can recover
        </Cap>
      </div>
    </AbsoluteFill>
  );
}

/* ======================================================================= 10 CLOSE */
export function Close() {
  const f = useCurrentFrame();
  const id = "close";
  const borrow = at(id, "borrowing");
  const six = at(id, "six");
  const rateOut = interpolate(f, [six - 8, six + 4], [1, 0], clamp);
  const stats = [
    { v: "6", k: "stocks live on testnet", w: six },
    { v: "149", k: "contract tests passing", w: at(id, "hundred") },
    { v: "100%", k: "of claims linked to a real tx", w: at(id, "every") },
  ];
  const end = at(id, "karryr");
  const endP = useIn(end, 20);
  return (
    <AbsoluteFill>
      <Bg />
      {/* rate lock for Aave borrowers */}
      <div style={{ position: "absolute", left: 120, right: 120, top: 80, opacity: rateOut }}>
        <Appear at={borrow}>
          <Kicker>Also for Aave borrowers · no stock needed</Kicker>
          <H1 size={60} style={{ marginTop: 10 }}>
            Lock a fixed rate. <span style={{ color: C.green }}>Reactive settles it every period.</span>
          </H1>
        </Appear>
        <Appear at={at(id, "lock")} y={50} style={{ marginTop: 44 }}>
          <Explorer src="shots/x-base-ratelock.png" imgH={XH.ratelock} url={BS_B + "0x2f1cfd545efdc936b3aa6449ab9d94a05680f86c4f117ea5f36e8d49fe6419c0"} w={1200} h={520} focus={FOCUS.ratelock} zoomAt={at(id, "settles") + 4} zoomTo={0.75} />
          <Cap c={C.base}>Base · a period settled from the rate-lock position by a Reactive callback</Cap>
        </Appear>
      </div>
      <div style={{ position: "absolute", left: 120, right: 120, top: 150, display: "flex", gap: 30, opacity: (1 - endP) * (f >= six - 4 ? 1 : 0) }}>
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
        <Logo size={160} />
        <div style={{ fontFamily: SANS, fontSize: 44, fontWeight: 700, color: C.green, marginTop: 40 }}>Set it once.</div>
        <div style={{ fontFamily: SANS, fontSize: 64, fontWeight: 700, color: "white", marginTop: 10 }}>
          Your shares, <span style={{ color: C.green }}>paid wherever they are.</span>
        </div>
        <div style={{ fontFamily: MONO, fontSize: 30, color: C.muted, marginTop: 40 }}>karryr.vercel.app · github.com/Stella112/karryr</div>
        <div style={{ fontFamily: SANS, fontSize: 24, color: C.lasna, marginTop: 22, letterSpacing: 2 }}>REACTIVE OMNI BUILDATHON · SET IT AND FORGET IT TRACK</div>
      </AbsoluteFill>
    </AbsoluteFill>
  );
}
