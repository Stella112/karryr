import Link from "next/link";
import { index } from "@/lib/evidence";

export const dynamic = "force-dynamic";

// Each scenario is a shell script in contracts/script/scenario that runs one demo end to end on the live testnets
// and writes a run file to evidence/. The browser cannot hold keys or run them; this panel shows the exact command
// and links the latest run file produced by it.
const SCENARIOS = [
  { name: "THE DEMO: one record date, five people (Alice, Bob, Dami, Ezra, Chidi)", script: "demo-five.sh", prefix: "demo-five-" },
  { name: "Bridge with delivery delay (Phase 1)", script: "phase1-bridge.sh", prefix: "phase1-bridge-" },
  { name: "Record date with a holder mid-bridge — Alice (Phase 2)", script: "phase2-dividend.sh", prefix: "phase2-dividend-1" },
  { name: "Shares as loan collateral — Bob (Phase 3)", script: "phase3-collateral.sh", prefix: "phase3-collateral-" },
  { name: "Mandate repays real Aave debt (Phase 4)", script: "phase4-mandate.sh", prefix: "phase4-mandate-" },
  { name: "Dropped callback recovered by the watchdog (Phase 5)", script: "phase5-watchdog.sh", prefix: "phase5-watchdog-" },
  { name: "10-for-1 split vs a naive market — Chidi (Phase 6)", script: "phase6-split.sh", prefix: "phase6-split-" },
  { name: "Vesting, claim link, vault, Claims — Dami, Ezra (Phase 7)", script: "phase7-rights.sh", prefix: "phase7-rights-" },
  { name: "Mandate reinvest + savings (Phase 8)", script: "phase8-options.sh", prefix: "phase8-options-" },
  { name: "Fixed-rate lock on Aave USDC (P2)", script: "phase9-rateswap.sh", prefix: "phase9-rateswap-" },
  { name: "Cross-chain cash netting (P2)", script: "phase9-netting.sh", prefix: "phase9-netting-" },
];

export default function Demo() {
  const runs = index().runs;
  return (
    <>
      <h1>Demo control <span className="tag">DEMO</span></h1>
      <p className="lead">
        Clearly labelled demo panel. Each step is a scenario script run from a terminal with the deployer key in <code>.env</code>
        (keys never reach this site). After it finishes, its run file appears here and in Evidence.
      </p>
      <div className="grid">
        {SCENARIOS.map((s) => {
          const last = runs.filter((r) => r.startsWith(s.prefix)).sort().at(-1);
          return (
            <div className="card demo" key={s.script}>
              <div className="k">{s.name}</div>
              <p className="mono" style={{ margin: "8px 0" }}>./contracts/script/scenario/{s.script}</p>
              {last ? <Link href={`/evidence?run=${encodeURIComponent(last)}`}>latest run: {last}</Link> : <span className="small">no run yet</span>}
            </div>
          );
        })}
      </div>
    </>
  );
}
