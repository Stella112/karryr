// Copies ../evidence/*.json into src/data/evidence and writes an index, so the app (and a Vercel build rooted at web/)
// reads deployments and scenario runs from the real run files. Never copies .env or anything that is not .json/.csv.
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const src = path.resolve(here, "..", "..", "evidence");
const dst = path.resolve(here, "..", "src", "data", "evidence");
fs.mkdirSync(dst, { recursive: true });

const index = { deployments: [], runs: [], reports: [] };
if (fs.existsSync(src)) {
  for (const f of fs.readdirSync(src).sort()) {
    if (!/\.(json|csv)$/.test(f) || f.startsWith(".")) continue;
    fs.copyFileSync(path.join(src, f), path.join(dst, f));
    if (f.endsWith(".csv")) index.reports.push(f);
    else if (f.startsWith("deploy-")) index.deployments.push(f);
    else index.runs.push(f);
  }
}
fs.writeFileSync(path.join(dst, "index.json"), JSON.stringify(index, null, 1));
console.log(`evidence synced: ${index.deployments.length} deployments, ${index.runs.length} runs, ${index.reports.length} reports`);
