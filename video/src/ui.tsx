import React from "react";
import { AbsoluteFill, Img, interpolate, spring, staticFile, useCurrentFrame, useVideoConfig } from "remotion";
import { loadFont } from "@remotion/google-fonts/Inter";
import { loadFont as loadMono } from "@remotion/google-fonts/JetBrainsMono";
import timeline from "./timeline.json";

export const { fontFamily: SANS } = loadFont("normal", { weights: ["400", "500", "600", "700", "800"], subsets: ["latin"] });
export const { fontFamily: MONO } = loadMono("normal", { weights: ["400", "600"], subsets: ["latin"] });

export const FPS = 30;
export const LEAD = 0.3; // silence before each scene's voice
export const TAIL = 0.35; // after

export const C = {
  ink: "#16181d",
  paper: "#f4f3ef",
  night: "#0b0d12",
  green: "#10b981",
  greenSoft: "#d1fae5",
  red: "#f43f5e",
  amber: "#f59e0b",
  base: "#2f6bff",
  uni: "#f50db4",
  lasna: "#8b5cf6",
  muted: "rgba(255,255,255,0.55)",
};

type Word = { t: number; d: number; w: string };
type Scene = { id: string; text: string; audio: string; dur: number; words: Word[] };
export const SCENES = (timeline as Scene[]).map((s) => ({ ...s, frames: Math.ceil((s.dur + LEAD + TAIL) * FPS) }));
export const sceneOf = (id: string) => SCENES.find((s) => s.id === id)!;

/** Frame (scene-local) at which the nth occurrence of `word` (prefix match, case-insensitive) starts. */
export function at(id: string, word: string, nth = 0, shift = 0): number {
  const s = sceneOf(id);
  const hits = s.words.filter((w) => w.w.toLowerCase().replace(/[^a-z0-9']/g, "").startsWith(word.toLowerCase()));
  const w = hits[nth] ?? hits[hits.length - 1];
  if (!w) throw new Error(`word "${word}" not found in ${id}`);
  return Math.round((w.t + LEAD + shift) * FPS);
}

export function useIn(start: number, damping = 18) {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  return spring({ frame: f - start, fps, config: { damping, mass: 0.7 } });
}

export const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;

/** Fade + rise in at `at`, optional fade out at `out`. */
export function Appear({ at: start, out, y = 28, x = 0, scale = 1, children, style }: { at: number; out?: number; y?: number; x?: number; scale?: number; children: React.ReactNode; style?: React.CSSProperties }) {
  const f = useCurrentFrame();
  const p = useIn(start);
  const o = out !== undefined ? interpolate(f, [out, out + 10], [1, 0], clamp) : 1;
  return (
    <div
      style={{
        opacity: Math.min(p, 1) * o,
        transform: `translate(${(1 - p) * x}px, ${(1 - p) * y}px) scale(${scale + (1 - scale) * p})`,
        ...style,
      }}
    >
      {children}
    </div>
  );
}

export function Bg({ dark = true }: { dark?: boolean }) {
  const f = useCurrentFrame();
  const a = Math.sin(f / 90) * 60;
  const b = Math.cos(f / 110) * 80;
  if (!dark)
    return (
      <AbsoluteFill style={{ background: C.paper }}>
        <AbsoluteFill style={{ background: `radial-gradient(900px 600px at ${70 + a / 10}% ${20 + b / 20}%, rgba(16,185,129,0.10), transparent 70%), radial-gradient(800px 600px at ${15 - a / 12}% ${85}%, rgba(139,92,246,0.08), transparent 70%)` }} />
      </AbsoluteFill>
    );
  return (
    <AbsoluteFill style={{ background: C.night }}>
      <AbsoluteFill style={{ background: `radial-gradient(1000px 700px at ${75 + a / 8}% ${15 + b / 15}%, rgba(16,185,129,0.16), transparent 70%), radial-gradient(900px 700px at ${10 - a / 10}% ${90}%, rgba(139,92,246,0.18), transparent 70%)` }} />
      <AbsoluteFill
        style={{
          backgroundImage: "linear-gradient(rgba(255,255,255,0.035) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.035) 1px, transparent 1px)",
          backgroundSize: "64px 64px",
          maskImage: "radial-gradient(ellipse at center, black 30%, transparent 80%)",
        }}
      />
    </AbsoluteFill>
  );
}

export function Kicker({ children, color = C.green }: { children: React.ReactNode; color?: string }) {
  return <div style={{ fontFamily: SANS, fontSize: 22, fontWeight: 700, letterSpacing: 3, textTransform: "uppercase", color }}>{children}</div>;
}

export function Pill({ children, color = C.green, dark = true, size = 26 }: { children: React.ReactNode; color?: string; dark?: boolean; size?: number }) {
  return (
    <span
      style={{
        display: "inline-flex",
        alignItems: "center",
        gap: 10,
        padding: `${size * 0.4}px ${size * 0.8}px`,
        borderRadius: 999,
        fontFamily: SANS,
        fontWeight: 600,
        fontSize: size,
        color: dark ? "white" : C.ink,
        background: dark ? `${color}26` : `${color}1f`,
        border: `2px solid ${color}`,
        boxShadow: `0 0 40px ${color}40`,
        whiteSpace: "nowrap",
      }}
    >
      {children}
    </span>
  );
}

export function Logo({ size = 120, dark = true }: { size?: number; dark?: boolean }) {
  return (
    <div style={{ display: "flex", alignItems: "center", gap: size * 0.28 }}>
      <div
        style={{
          width: size,
          height: size,
          borderRadius: size * 0.24,
          background: dark ? "white" : C.ink,
          color: dark ? C.ink : "white",
          display: "flex",
          alignItems: "center",
          justifyContent: "center",
          fontFamily: SANS,
          fontWeight: 800,
          fontSize: size * 0.5,
        }}
      >
        K
      </div>
      <div style={{ fontFamily: SANS, fontWeight: 800, fontSize: size * 0.62, letterSpacing: size * 0.02, color: dark ? "white" : C.ink }}>KARRYR</div>
    </div>
  );
}

/** A browser window showing a screenshot. `scroll` (px of the image at full width) pans down. */
export function Browser({ src, url, w, h, scroll = 0, dark = false, children }: { src: string; url: string; w: number; h: number; scroll?: number; dark?: boolean; children?: React.ReactNode }) {
  const bar = 46;
  const scale = w / 1920;
  return (
    <div style={{ width: w, height: h, borderRadius: 22, overflow: "hidden", background: dark ? "#16181f" : "white", boxShadow: "0 40px 120px rgba(0,0,0,0.35), 0 0 0 1px rgba(0,0,0,0.08)", position: "relative" }}>
      <div style={{ height: bar, display: "flex", alignItems: "center", gap: 9, padding: "0 18px", background: dark ? "#1d2029" : "#ecebe6", borderBottom: "1px solid rgba(0,0,0,0.06)" }}>
        {["#ff5f57", "#febc2e", "#28c840"].map((c) => (
          <div key={c} style={{ width: 13, height: 13, borderRadius: 7, background: c }} />
        ))}
        <div style={{ marginLeft: 16, flex: 1, height: 28, borderRadius: 14, background: dark ? "#11131a" : "white", color: dark ? "#9aa3b2" : "#555", fontFamily: SANS, fontSize: 15, display: "flex", alignItems: "center", padding: "0 14px", overflow: "hidden", whiteSpace: "nowrap" }}>
          🔒 {url}
        </div>
      </div>
      <div style={{ position: "absolute", top: bar, left: 0, width: w, height: h - bar, overflow: "hidden" }}>
        <Img src={staticFile(src)} style={{ width: w, transform: `translateY(${-scroll * scale}px)` }} />
        {children}
      </div>
    </div>
  );
}

export type Box = { x: number; y: number; w: number; h: number };

/**
 * An explorer page (real transaction) in a browser frame. At `zoomAt` the camera moves onto `focus` (image px) and a
 * glowing box marks the line that proves the claim. `imgH` = the screenshot's height.
 */
export function Explorer({ src, url, w, h, focus, zoomAt, zoomTo = 0.72, imgH = 1080, color = C.green, startY = 0 }: { src: string; url: string; w: number; h: number; focus?: Box; zoomAt?: number; zoomTo?: number; imgH?: number; color?: string; startY?: number }) {
  const f = useCurrentFrame();
  const { fps } = useVideoConfig();
  const bar = 46;
  const vh = h - bar;
  const s0 = w / 1920;
  const p = focus && zoomAt !== undefined ? spring({ frame: f - zoomAt, fps, config: { damping: 22, mass: 1 } }) : 0;
  let s = s0,
    tx = 0,
    ty = -startY * s0;
  if (focus) {
    const s1 = Math.min((w * zoomTo) / focus.w, (vh * 0.42) / focus.h, s0 * 2.6);
    const tx1 = w / 2 - (focus.x + focus.w / 2) * s1;
    const ty1 = vh / 2 - (focus.y + focus.h / 2) * s1;
    s = s0 + (s1 - s0) * p;
    tx = tx1 * p;
    ty = ty + (ty1 - ty) * p;
  }
  const hl = focus && zoomAt !== undefined ? interpolate(f, [zoomAt + 8, zoomAt + 18], [0, 1], clamp) : 0;
  const pulse = 0.6 + 0.4 * Math.sin(f / 6);
  return (
    <div style={{ width: w, height: h, borderRadius: 22, overflow: "hidden", background: "#111318", boxShadow: "0 40px 120px rgba(0,0,0,0.5), 0 0 0 1px rgba(255,255,255,0.08)", position: "relative" }}>
      <div style={{ height: bar, display: "flex", alignItems: "center", gap: 9, padding: "0 18px", background: "#1b1e26" }}>
        {["#ff5f57", "#febc2e", "#28c840"].map((c) => (
          <div key={c} style={{ width: 13, height: 13, borderRadius: 7, background: c }} />
        ))}
        <div style={{ marginLeft: 16, flex: 1, height: 28, borderRadius: 14, background: "#0f1116", color: "#aab2c0", fontFamily: MONO, fontSize: 14, display: "flex", alignItems: "center", padding: "0 14px", overflow: "hidden", whiteSpace: "nowrap" }}>
          🔒 {url}
        </div>
      </div>
      <div style={{ position: "absolute", top: bar, left: 0, width: w, height: vh, overflow: "hidden" }}>
        <div style={{ position: "absolute", left: 0, top: 0, width: 1920, height: imgH, transformOrigin: "0 0", transform: `translate(${tx}px, ${ty}px) scale(${s})` }}>
          <Img src={staticFile(src)} style={{ width: 1920, height: imgH, display: "block" }} />
          {focus && (
            <div
              style={{
                position: "absolute",
                left: focus.x - 10,
                top: focus.y - 8,
                width: focus.w + 20,
                height: focus.h + 16,
                borderRadius: 10,
                border: `${3 / Math.max(s, 0.3)}px solid ${color}`,
                boxShadow: `0 0 ${30 * pulse}px ${color}, inset 0 0 ${18 * pulse}px ${color}55`,
                opacity: hl,
              }}
            />
          )}
        </div>
      </div>
    </div>
  );
}

/** Chain badge. */
export function Chain({ name, color, sub, w = 300, glow = 0, children }: { name: string; color: string; sub?: string; w?: number; glow?: number; children?: React.ReactNode }) {
  return (
    <div
      style={{
        width: w,
        padding: "22px 26px",
        borderRadius: 26,
        background: "rgba(255,255,255,0.05)",
        border: `2px solid ${color}`,
        boxShadow: `0 0 ${20 + 60 * glow}px ${color}${glow > 0.05 ? "aa" : "40"}`,
        fontFamily: SANS,
        color: "white",
      }}
    >
      <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
        <div style={{ width: 16, height: 16, borderRadius: 8, background: color, boxShadow: `0 0 16px ${color}` }} />
        <div style={{ fontSize: 30, fontWeight: 700 }}>{name}</div>
      </div>
      {sub && <div style={{ marginTop: 6, fontSize: 19, color: C.muted }}>{sub}</div>}
      {children}
    </div>
  );
}

export const H1 = ({ children, color = "white", size = 76, style }: { children: React.ReactNode; color?: string; size?: number; style?: React.CSSProperties }) => (
  <div style={{ fontFamily: SANS, fontWeight: 800, fontSize: size, lineHeight: 1.04, letterSpacing: -2, color, ...style }}>{children}</div>
);
