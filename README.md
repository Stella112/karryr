# KARRYR

**Your shares. Paid wherever they are.**

KARRYR is an automatic share office for tokenized stocks that live on more than one blockchain. It keeps the official
list of who owns what on every chain, pays each dividend to the right person (even while their shares are moving
between chains or locked in a loan), runs stock splits safely on all chains at once, and freezes payouts everywhere if
money is drained on one chain. Nobody presses a button: it all runs on **Reactive Network**.

Built for the Reactive Omni Buildathon, track *Set It and Forget It* (Nov 5 – Dec 5, 2026). Testnets only.

**Live app:** https://karryr.vercel.app · **Code:** https://github.com/Stella112/karryr · **Proof of every claim:** [docs/CLAIMS.md](docs/CLAIMS.md)

![KARRYR landing page](docs/img/landing.png)

## Try it in 2 minutes

1. Open **https://karryr.vercel.app** and read the hero card: Alice moved 100 shares between chains right at the record
   date. A simple snapshot pays her 0; KARRYR paid her 50 kUSD. That happened live on testnet.
2. Click **Open dashboard**, then **see Alice**: her shares on Base and Unichain, the dividend she received (each line
   links to the real transaction), and what the company announced (dividend paid to everyone, 10-for-1 split completed).
3. Switch the stock (top left) to **kGOOG**: the green pill says the **drain guard** is watching both chains.
4. Connect any browser wallet (the picker lists every wallet you have installed) to look up your own address, move
   shares between chains, or choose where your dividends go.
5. Open **Advanced → Ledger** for the live books: supply on Base + supply on Unichain + in transit = total issued, read
   from chain right now. **Advanced → Evidence** lists every recorded transaction with explorer links.

![Dashboard: Alice's shares, dividends and the company's actions](docs/img/dashboard.png)

## How it uses Reactive Omni

Every step is an on-chain event, a Reactive reaction on Lasna, and a callback to the destination chain
(`requestCallbackV_1_0`), each with its own transaction hash. Four Reactive contracts per stock:

| Reactive contract | Listens to (Base + Unichain + Lasna cron) | Sends (callbacks) |
|---|---|---|
| **KarryrRegister**: the official books | transfers, bridge burns, dividend declarations, splits, payments, Acks; cron for record dates and paydays | mint the bridged shares, fund and pay each chain's dividend, pause / commit / resume a split |
| **KarryrWatchdog** | every command the Register sends and every Ack that comes back | re-sends any command not confirmed in 90 s, with more gas each time |
| **KarryrGuard**: drain alarm | the dividend cash leaving each chain's Payout, and every `Paid` / `Funded` | freezes payouts on **every** chain when money leaves with no payment behind it |
| **KarryrMandateAgent** | dividends paid on Unichain for holders whose loan is on Base | repays that holder's Aave debt on Base |

Measured live over 25 transfers: an event on Base reaches the Register on Lasna in 0–1 s, and a callback reaches
Unichain about 3 s later. A full move between chains takes about 38 s, including a deliberate 30 s safety delay
([docs/JUDGE.md](docs/JUDGE.md#latency)).

![How it works, from the landing page](docs/img/how-it-works.png)

## Proven live

| What | Result | Evidence |
|---|---|---|
| Five people, one record date (bridging at the record date, a loan, vesting, a gift link, a split) on kAMZN | dividend 1,320 / 1,320 kUSD paid with no user action; 10-for-1 split completed on both chains; books balance | `evidence/demo-five-1796426699.json` |
| Same run on kGOOG, the stock with the drain guard | guard watched the whole run and never fired (both gates: 0 freezes); dividend 1,160 / 1,160 kUSD paid (610 Base + 550 Unichain); split completed | `evidence/demo-five-1796473612.json` |
| Drain drill on kGOOG: exploit a deliberately vulnerable vault on Base | payouts frozen on Base **1 s** and on Unichain **2 s** after the exploit; both freezes name the exploit tx; a payout on Unichain was refused (`Frozen()`) and its 999,450 kUSD stayed put; the issuer then released both | `evidence/guard-drill-1796474011.json` |
| Bridge latency, 25 transfers | 38 s end to end (30 s of it a deliberate delay) | `evidence/latency-bridge-1796380887.json` |
| Contract tests | 149 / 149 pass (unit, multi-chain scenarios, gas budgets) | `cd contracts && forge test` |

### The drain guard, caught in the act

A deliberately vulnerable vault on Base was drained (5,000 kUSD). One second later Base's payouts were frozen, and two
seconds later Unichain's, before anything there could be touched. This is the dashboard during the freeze:

![Dashboard during the live drill: payouts frozen by the drain guard](docs/img/guard-frozen.png)

| Step | Chain | Transaction |
|---|---|---|
| Exploit: 5,000 kUSD leaves the vault with no payment behind it | Base | [0x421a…a07f](https://sepolia.basescan.org/tx/0x421a737561d14fddfc68481c991480c583657cfe23b46000c0f53c987182a07f) |
| Guard (Lasna) callback freezes Base payouts, +1 s | Base | [0x407e…d812](https://sepolia.basescan.org/tx/0x407e7e72edb229eb0235d2ba80a03014d6b26a8523a618986ef24b41ecabd812) |
| Same alarm freezes Unichain payouts, +2 s | Unichain | [0x9a1b…328d](https://sepolia.uniscan.xyz/tx/0x9a1b14feb698b12ece29769c64e2b56baead3edbcfacecc7cf202677f7a9328d) |
| Issuer reviews and releases | Base / Unichain | [0xccfa…6f6f](https://sepolia.basescan.org/tx/0xccfa2d517c60ad90425192a46f8a1ee2dc3ea5f07d642bce597b23b844c56f6f) / [0x7898…6161](https://sepolia.uniscan.xyz/tx/0x7898d18561f882a0680dc46477dd75a1ed8a0ae70c5f2a6fd497b1d089296161) |

<details><summary>More screenshots: live ledger and evidence pages</summary>

![Live ledger: supply on both chains always adds up](docs/img/ledger.png)

![Evidence page: every recorded transaction, linked](docs/img/evidence.png)

</details>

## The problem

Tokenized stocks now trade on several chains and inside DeFi contracts, and the paper-world machinery for corporate
actions does not follow them:

- **Holders can't be enumerated across chains and contracts.** LayerZero's tokenized-equities write-up calls corporate
  actions the requirement teams most often underestimate: an issuer cannot pay a dividend to holders it cannot
  enumerate across every chain where the token exists. Tokens held by an AMM, a lending market or a bridge are held by
  the contract, not by their economic owner. — [LayerZero: Tokenized Equities](https://layerzero.network/blog/tokenized-equities)
  (the brief dates this to Aug 2026; the post's date is UNVERIFIED), [Allium: Corporate actions for tokenized securities](https://www.allium.so/blog/corporate-actions-for-tokenized-securities/)
- **Multipliers break naive accounting.** RWA.xyz found reported supply of Robinhood's tokenized stocks overstated by
  about 64,000 tokens — a 56% discrepancy across 21 tokens (as of Jan 23, 2026) — because third parties apply plain
  ERC-20 logic to tokens whose supply is adjusted by an internal multiplier (return of capital, reverse splits). —
  [RWA.xyz](https://app.rwa.xyz/blog/robinhoods-tokenized-stocks-the-good-the-bad-and-the-fix), [Odaily](https://www.odaily.news/en/post/5209117)
- **Incumbents are prototyping exactly this.** Swift and Chainlink demonstrated an automated cash dividend on tokenized
  equities across four blockchains (Swift Hackathon, presented at Sibos, Oct 1, 2026) — a controlled demo, not a
  production service. — [Chainlink blog](https://chain.link/blog/chainlink-swift-hackathon-2026), [The Token Press](https://www.thetokenpress.com/article/chainlink-demonstrates-tokenized-dividends-across-four-blockchains-975bfccb)
- **Tokenized securities are going mainstream.** DTCC launched its Tokenization Service on Oct 28, 2026 (20
  participants at launch, transfers on Canton and a private Besu chain). — [Crypto Briefing](https://cryptobriefing.com/dtcc-launches-tokenization-service-150-firms/),
  [JD Supra](https://www.jdsupra.com/legalnews/the-launch-of-dtcc-s-tokenization-5481374/)

- **Splits are unsafe today.** On Coinbase B20 tokens the operator can change the multiplier instantly; the standard
  recommends wrapping the change in an on-chain announcement but does not enforce it, and Aave's assessment warns of
  mispricing if the token and its price feed update out of sync. — [Aave governance: Coinbase B20 assessment](https://governance.aave.com/t/coinbase-b20-equities-on-base-assessments/25690),
  [Base: B20](https://www.base.org/blog/b20-tokenized-stocks-on-base). Chainlink's tokenized-equity feeds rely on
  issuer-coordinated pauses around splits and note that smoothing can delay liquidations. — [Chainlink: Coinbase B20 feeds](https://docs.chain.link/data-feeds/tokenized-equity-feeds/coinbase),
  [Chainlink: tokenized equity feeds](https://docs.chain.link/data-feeds/tokenized-equity-feeds)
- **Today's fixes hurt users.** Jupiter suspends xStock lending vaults 24 hours before a corporate action (dividend,
  split or merger) and blocks every action meanwhile, including repaying debt and adding collateral. KARRYR pauses
  only risky actions during a split and keeps repayment open. — [Jupiter docs: xStocks](https://docs.jup.ag/user-docs/earn/lend/borrow/xstocks)
- *From the project's own research, not independently verified here:* "416 of 1,101 xStocks reported an outdated split
  multiplier", and a DTCC digital-assets executive naming corporate actions on loan collateral the hardest case. xStocks
  publishes current and historical multipliers per network: [xStocks docs: multipliers](https://docs.xstocks.fi/developers/multipliers).

## How KARRYR differs

| Problem | KARRYR |
|---|---|
| Holder enumeration across chains | The Register on Lasna mirrors every holder on every chain from events (snapshot-on-write at the record time) |
| Tokens in flight at the record date | Burned-but-not-minted transfers are credited to the recipient on the destination chain (**KARRYR Proof** invariant: supply A + supply B + in transit = total issued) |
| Tokens held by contracts | **KARRYR Rights**: lending collateral, vesting, claim links and vaults attribute the dividend to the real owner; the contract gets nothing |
| Trust in the snapshot | Each chain's Payout re-verifies the Register's snapshot against its own timestamped checkpoints before funding; any mismatch means no Ack and the dividend never opens |
| Splits on several chains | **KARRYR Sync**: pause → commit (multiplier + rescale lending price, pool, orders, alerts) → resume, resume only after every chain acked; abortable only before commit |
| Keepers | None: payments, mandates, resends and splits run from Reactive cron and events. A **Watchdog** re-sends unconfirmed commands with stepped gas |
| What holders do with dividends | **Mandates**: repay real Aave v3 debt, reinvest via a pool, or save — at pay time, with no user action |
| A drain on one chain | **KARRYR Guard**: every payment is announced just before the cash moves; cash leaving with no payment behind it (or more paid than funded) freezes payouts on every chain within one callback. Nobody's funds are moved; the issuer releases after review |

## Repository

```
contracts/   Foundry: src/{reactive,base,shared,interfaces}, test/ (mock SYSTEM harness), script/ (deploy, scenario, latency, report)
web/         Next.js app (App Router, wagmi/viem) reading from chain and evidence/
evidence/    run files written by the scenario scripts: every tx hash, timestamps, results
docs/        BUILD_LOG, VERIFIED_ADDRESSES, ARCHITECTURE, CLAIMS, JUDGE, IDEAS
```

## Run it

Prerequisites: Foundry (solc 0.8.29), Node 20+, Python 3.11, and a `.env` at the repo root (see `.env.example`;
variable names only: `DEPLOYER_PRIVATE_KEY`, `DEPLOYER_ADDRESS`, `LASNA_RPC`, `BASE_SEPOLIA_RPC`, `UNICHAIN_SEPOLIA_RPC`).

```
cd contracts && forge test            # full suite: unit, scenario matrix, gas budgets
./script/deploy-phase8.sh             # deploy the full system on Lasna + Base Sepolia + Unichain Sepolia
./script/scenario/phase2-dividend.sh  # …and any other scenario in script/scenario/ — each writes evidence/<name>-<time>.json
python script/latency/bridge_latency.py 20   # latency over 20 bridge transfers, three clocks
python script/report/issuer_report.py ../evidence/deploy-phase7.json 1       # cap table + paid vs owed CSV
ASSET_NAME="KARRYR Alphabet" ASSET_SYMBOL=kGOOG OUT_JSON=deploy-asset-kgoog.json ./script/deploy-asset.sh   # one stock, all chains
ASSET_JSON=deploy-asset-kgoog.json ./script/deploy-guard.sh                  # add the drain guard to it
cd .. && DEPLOY_JSON=evidence/deploy-asset-kgoog.json contracts/script/scenario/demo-five.sh    # the five-person run
DEPLOY_JSON=evidence/deploy-asset-kgoog.json contracts/script/scenario/guard-drill.sh          # the drain drill
cd web && npm install && npm run dev      # the app at http://localhost:3000 (RPCs from web/.env.local)
```

Deploying needs testnet funds on all three chains (Lasna lREACT via the Reactive faucet on Ethereum Sepolia).

## Verify it

- **Addresses:** `docs/VERIFIED_ADDRESSES.md` — every address checked with `cast code`, per deployment.
- **Every claim → its proof:** `docs/CLAIMS.md` maps each statement in this README to a test and/or a live transaction.
- **Live runs:** `docs/BUILD_LOG.md` has every phase gate with tx hashes; `docs/JUDGE.md` (generated from `evidence/`)
  lists origin → reaction → callback hashes per scenario and the measured latency.
- **The app:** Ledger (live invariant), Holder, Issuer (state machine per chain), Evidence (every recorded tx, linked).

## Honest limits
- Multi-asset is one full stack per asset, listed in `KarryrAssetRegistry` (Base 0x40Cb3e7933623a9c1F8ff47B641470b05f95Cf84): kAAPL, kMSFT, kNVDA, kTSLA, kAMZN and kGOOG (the one with the drain guard). On kMSFT's first live dividend every holder was paid on both chains, but the Register missed Unichain's Paid events and stays PAYING; that Register predates the fix (`evidence/kmsft-dividend-1796398259.json`). The code now tracks the cumulative SettlementBalance and anyone can call `KarryrPayout.syncPaid` to heal missed events (tested; live on kNVDA, whose first dividend closed at 1160 = 660 Base + 500 Unichain, `evidence/knvda-dividend-1796402389.json`. A lost event healed by syncPaid is shown in tests only). The full five-person run on kTSLA paid everyone and closed (`evidence/ktsla-demo-partial.json`), but its split committed on both chains and never resumed: Unichain's Ack was dropped while the Register was in debt. `KarryrControl.reAck` now recovers that (tested; kTSLA's Control predates it). On the fresh, fully funded kAMZN stack the full run passed end to end: dividend closed 1320/1320 and the split completed on both chains (`evidence/demo-five-1796426699.json`).

- **Capacity per dividend:** at most 16 holders and 20 beneficiaries (direct + custody) per chain, set by the 700k gas
  budget per reaction. Over the limit, the Register refuses the dividend at the cut (state FAILED, nothing paid) —
  observed live on `deploy-phase10-a.json`, dividend 5. Each five-person demo run therefore uses a fresh deployment.
- **Reactive fees:** reactive contracts pay per reaction. A busy Register (bridges, transfers, Acks, 10-second ticks)
  used 3–4 lREACT in a few hours. **While a reactive contract is in debt, Reactive drops the events it would have
  delivered — they are not replayed after `SYSTEM.depositTo` pays the debt** (observed live on `deploy-phase10-c.json`:
  8 bridge burns and 2 mints emitted during an outage never reached the Register; its Base supply mirror reads 1,428
  against 1,420 on-chain, and those 8 transfers were never minted). The Register's own invariant still balances on its
  mirror; the divergence would be caught at the next dividend by the Payout's re-verification against the chain
  (`SupplyMismatch`, no Ack, dividend never opens) — a safe stop, but a stuck one. Recovery is now built: anyone can replay a
  missed burn or mint (`KarryrBridge.replayBurn/replayMint`) and resync supply or a holder (`KarryrStock.syncSupply/
  syncHolder`); `contracts/script/recovery/recover.py` finds and recovers everything missed — proven live on
  `deploy-phase11.json`. Still keep reactive contracts funded and watch `debt()`.

- **Drain guard:** only stacks deployed with it are protected (kGOOG). kAAPL–kAMZN were deployed before it and their
  contracts cannot be changed. It assumes the logs of one transaction arrive in order. A guard in debt can miss a
  payment announcement and then freeze on the next payment: that fails safe (payouts frozen, nobody's money moves, the
  issuer releases). A pay command that arrives while frozen is not acked; holders can `claim` after the release. The
  live drill drains `KarryrDrillVault`, a deliberately vulnerable contract watched by the guard, because the real
  Payout has no way to lose money to test with.

Testnets only; kUSD is a demo stablecoin; the pool, orders, alerts and the USD router are labelled demos; the naive
lending market is a control for comparison. Deviations from the brief are logged in `docs/BUILD_LOG.md`.
