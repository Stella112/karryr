import React from "react";
import { AbsoluteFill, Audio, interpolate, Sequence, staticFile, useCurrentFrame } from "remotion";
import { Alice, Close, Dash, Five, Guard, Hook, How, Proof, Solution, Split, Teaser } from "./scenes";
import { clamp, FPS, LEAD, SANS, SCENES } from "./ui";

const VIEWS: Record<string, React.FC> = { hook: Hook, solution: Solution, alice: Alice, teaser: Teaser, five: Five, split: Split, how: How, proof: Proof, guard: Guard, dash: Dash, close: Close };
export const TAIL_FRAMES = 36; // hold the end card
export const totalFrames = SCENES.reduce((a, s) => a + s.frames, 0) + TAIL_FRAMES;

function starts() {
  let t = 0;
  return SCENES.map((s) => {
    const st = t;
    t += s.frames;
    return st;
  });
}

/** Scene wrapper: a quick blur-fade in. */
function Enter({ children, frames, last }: { children: React.ReactNode; frames: number; last: boolean }) {
  const f = useCurrentFrame();
  const o = interpolate(f, [0, 9], [0, 1], clamp);
  const out = last ? 1 : interpolate(f, [frames - 6, frames], [1, 0.0], clamp);
  return <AbsoluteFill style={{ opacity: o * out, filter: `blur(${(1 - o) * 8}px)` }}>{children}</AbsoluteFill>;
}

/** Captions from the voice's word timings, grouped at pauses (max 8 words), current word highlighted. */
function Captions() {
  const f = useCurrentFrame();
  const st = starts();
  const i = st.findIndex((s, k) => f >= s && f < s + SCENES[k].frames);
  if (i < 0) return null;
  const sc = SCENES[i];
  const t = (f - st[i]) / FPS - LEAD;
  const groups: { a: number; b: number; w: { t: number; d: number; w: string }[] }[] = [];
  let cur: { t: number; d: number; w: string }[] = [];
  sc.words.forEach((w, k) => {
    const prev = sc.words[k - 1];
    if (cur.length && (cur.length >= 8 || (prev && w.t - (prev.t + prev.d) > 0.22))) {
      groups.push({ a: cur[0].t, b: cur[cur.length - 1].t + cur[cur.length - 1].d, w: cur });
      cur = [];
    }
    cur.push(w);
  });
  if (cur.length) groups.push({ a: cur[0].t, b: cur[cur.length - 1].t + cur[cur.length - 1].d, w: cur });
  const g = groups.find((x, k) => t >= x.a - 0.05 && t < (groups[k + 1]?.a ?? x.b + 0.6));
  if (!g) return null;
  return (
    <AbsoluteFill style={{ justifyContent: "flex-end", alignItems: "center", paddingBottom: 34, pointerEvents: "none" }}>
      <div style={{ maxWidth: 1500, padding: "12px 26px", borderRadius: 16, background: "rgba(10,12,16,0.78)", backdropFilter: "blur(6px)", fontFamily: SANS, fontSize: 34, fontWeight: 600, color: "rgba(255,255,255,0.92)", textAlign: "center", lineHeight: 1.3 }}>
        {g.w.map((w, k) => (
          <span key={k} style={{ color: t >= w.t && t < w.t + w.d + 0.08 ? "#34d399" : undefined }}>
            {w.w}
            {k < g.w.length - 1 ? " " : ""}
          </span>
        ))}
      </div>
    </AbsoluteFill>
  );
}

export function KarryrDemo() {
  const st = starts();
  return (
    <AbsoluteFill style={{ background: "#0b0d12" }}>
      {SCENES.map((s, i) => {
        const View = VIEWS[s.id];
        const last = i === SCENES.length - 1;
        return (
          <Sequence key={s.id} from={st[i]} durationInFrames={s.frames + (last ? TAIL_FRAMES : 0)}>
            <Enter frames={s.frames} last={last}>
              <View />
            </Enter>
            <Sequence from={Math.round(LEAD * FPS)}>
              <Audio src={staticFile(s.audio)} />
            </Sequence>
          </Sequence>
        );
      })}
      <Captions />
    </AbsoluteFill>
  );
}
