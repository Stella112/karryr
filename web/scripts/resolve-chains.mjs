// Resolves, once, which chain every tx hash in the evidence run files lives on, and caches it in
// src/data/evidence/tx-chains.json (data derived from chain: eth_getTransactionByHash). Keeps earlier results.
// RPC URLs: from the environment (LASNA_RPC, BASE_SEPOLIA_RPC, UNICHAIN_SEPOLIA_RPC; .env.local is loaded), else
// public endpoints. Never prints them.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const dir = path.resolve(here, "..", "src", "data", "evidence");
const envFile = path.resolve(here, "..", ".env.local");
if (fs.existsSync(envFile)) {
  for (const line of fs.readFileSync(envFile, "utf8").split(/\r?\n/)) {
    const m = line.match(/^([A-Z_]+)=(.*)$/);
    if (m && !process.env[m[1]]) process.env[m[1]] = m[2];
  }
}
const RPC = {
  5318007: process.env.LASNA_RPC || "https://lasna-rpc.rnk.dev/",
  84532: process.env.BASE_SEPOLIA_RPC || "https://sepolia.base.org",
  1301: process.env.UNICHAIN_SEPOLIA_RPC || "https://sepolia.unichain.org",
};
const out = path.resolve(here, "..", "src", "data", "tx-chains.json");
const cache = fs.existsSync(out) ? JSON.parse(fs.readFileSync(out, "utf8")) : {};

const hashes = new Set();
// 32-byte values under these keys are ids, not transactions
const NOT_TX = /(commandid|command|transferid|codehash|blockhash|topics|^cmd|fundcommand)/i;
const walk = (v, key = "") => {
  if (typeof v === "string" && /^0x[0-9a-fA-F]{64}$/.test(v)) { if (!NOT_TX.test(key)) hashes.add(v.toLowerCase()); }
  else if (Array.isArray(v)) v.forEach((x) => walk(x, key));
  else if (v && typeof v === "object") Object.entries(v).forEach(([k, x]) => walk(x, k));
};
const idx = JSON.parse(fs.readFileSync(path.join(dir, "index.json"), "utf8"));
for (const f of [...idx.runs, ...idx.deployments]) walk(JSON.parse(fs.readFileSync(path.join(dir, f), "utf8")));

async function onChain(id, hash) {
  try {
    const r = await fetch(RPC[id], {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_getTransactionByHash", params: [hash] }),
      signal: AbortSignal.timeout(15000),
    });
    const j = await r.json();
    return !!j.result;
  } catch {
    return false;
  }
}

const todo = [...hashes].filter((h) => !(h in cache));
console.log(`tx chains: ${todo.length} to resolve of ${hashes.size}`);
let done = 0;
const queue = [...todo];
await Promise.all(
  Array.from({ length: 8 }, async () => {
    while (queue.length) {
      const h = queue.shift();
      for (const id of [5318007, 84532, 1301]) {
        if (await onChain(id, h)) {
          cache[h] = id;
          break;
        }
      }
      if (!(h in cache)) cache[h] = null;
      done++;
      if (done % 25 === 0) { fs.writeFileSync(out, JSON.stringify(cache)); process.stdout.write(`${done}/${todo.length}
`); }
    }
  }),
);
fs.writeFileSync(out, JSON.stringify(cache));
const found = Object.values(cache).filter((v) => v).length;
console.log(`tx chains: ${hashes.size} hashes, ${done} newly resolved, ${found} found on a chain`);
