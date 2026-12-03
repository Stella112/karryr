import "server-only";
import fs from "node:fs";
import path from "node:path";

const DIR = path.join(process.cwd(), "src", "data", "evidence");

export type Index = { deployments: string[]; runs: string[]; reports: string[] };

export function index(): Index {
  try {
    return JSON.parse(fs.readFileSync(path.join(DIR, "index.json"), "utf8"));
  } catch {
    return { deployments: [], runs: [], reports: [] };
  }
}

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export function load(file: string): any {
  return JSON.parse(fs.readFileSync(path.join(DIR, path.basename(file)), "utf8"));
}

export function raw(file: string): string {
  return fs.readFileSync(path.join(DIR, path.basename(file)), "utf8");
}

/** The current full deployment: the highest-numbered deploy-phaseN.json that has a Register. */
export function current() {
  const files = index()
    .deployments.filter((f) => /^deploy-phase\d+\.json$/.test(f))
    .sort((a, b) => Number(a.match(/\d+/)![0]) - Number(b.match(/\d+/)![0]));
  for (let i = files.length - 1; i >= 0; i--) {
    const d = load(files[i]);
    if (d?.lasna?.register) return { file: files[i], ...d };
  }
  return null;
}

export type Hash = { label: string; hash: string };

/** Every 0x…64 hash in a run file, labelled with its JSON path. The chain is resolved on-chain (see resolveChain). */
export function hashesOf(run: unknown): Hash[] {
  const out: Hash[] = [];
  const seen = new Set<string>();
  const walk = (v: unknown, p: string) => {
    if (typeof v === "string" && /^0x[0-9a-fA-F]{64}$/.test(v)) {
      const key = `${p}|${v}`;
      if (!seen.has(key)) {
        seen.add(key);
        out.push({ label: p.replace(/^\./, ""), hash: v });
      }
    } else if (Array.isArray(v)) v.forEach((x, i) => walk(x, `${p}[${i}]`));
    else if (v && typeof v === "object") for (const [k, x] of Object.entries(v)) walk(x, `${p}.${k}`);
  };
  walk(run, "");
  return out;
}
