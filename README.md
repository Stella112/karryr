# KARRYR

An on-chain transfer agent for a tokenized stock that lives on more than one chain. KARRYR keeps the official
cross-chain record of kAAPL (a demo stock on Base Sepolia and Unichain Sepolia) on **Reactive Lasna**, and runs every
corporate action from it — dividends, splits, entitlements — with **no keeper**: each step is an on-chain event, a
Reactive reaction, and a destination callback, each with its own transaction hash.

Built for the Reactive Omni Buildathon (track: *Set It and Forget It*), Nov 5 – Dec 5, 2026.

**Live app:** https://karryr.vercel.app (reads from chain and from `evidence/`) · **Code:** https://github.com/Stella112/karryr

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
cd ../web && npm install && npm run dev      # the app at http://localhost:3000 (RPCs from web/.env.local)
```

Deploying needs testnet funds on all three chains (Lasna lREACT via the Reactive faucet on Ethereum Sepolia).

## Verify it

- **Addresses:** `docs/VERIFIED_ADDRESSES.md` — every address checked with `cast code`, per deployment.
- **Every claim → its proof:** `docs/CLAIMS.md` maps each statement in this README to a test and/or a live transaction.
- **Live runs:** `docs/BUILD_LOG.md` has every phase gate with tx hashes; `docs/JUDGE.md` (generated from `evidence/`)
  lists origin → reaction → callback hashes per scenario and the measured latency.
- **The app:** Ledger (live invariant), Holder, Issuer (state machine per chain), Evidence (every recorded tx, linked).

## Honest limits
- Multi-asset is one full stack per asset, listed in `KarryrAssetRegistry` (Base 0x40Cb3e7933623a9c1F8ff47B641470b05f95Cf84): kAAPL, kMSFT, kNVDA, kTSLA and kAMZN. On kMSFT's first live dividend every holder was paid on both chains, but the Register missed Unichain's Paid events and stays PAYING; that Register predates the fix (`evidence/kmsft-dividend-1796398259.json`). The code now tracks the cumulative SettlementBalance and anyone can call `KarryrPayout.syncPaid` to heal missed events (tested; live on kNVDA, whose first dividend closed at 1160 = 660 Base + 500 Unichain, `evidence/knvda-dividend-1796402389.json`. A lost event healed by syncPaid is shown in tests only). The full five-person run on kTSLA paid everyone and closed (`evidence/ktsla-demo-partial.json`), but its split committed on both chains and never resumed: Unichain's Ack was dropped while the Register was in debt. `KarryrControl.reAck` now recovers that (tested; kTSLA's Control predates it). On the fresh, fully funded kAMZN stack the full run passed end to end: dividend closed 1320/1320 and the split completed on both chains (`evidence/demo-five-1796426699.json`).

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

Testnets only; kUSD is a demo stablecoin; the pool, orders, alerts and the USD router are labelled demos; the naive
lending market is a control for comparison. Deviations from the brief are logged in `docs/BUILD_LOG.md`.
