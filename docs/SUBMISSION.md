# DoraHacks build form: text for each field

Copy each block into the matching field on https://dorahacks.io/hackathon/reactive-omni-buildathon/build.

---

## Logo

Upload `docs/img/logo.png` (512 × 512).

## Name of your Build

```
KARRYR
```

## Brief description of this Build

```
Set it and forget it for tokenized stocks: tell KARRYR once what your dividends should do, and Reactive Network pays the real owner on every chain, through bridges, loans, vaults and splits, with no keeper.
```

## Tags

```
Reactive Network, Set It and Forget It, Cross-chain, DeFi, RWA, Tokenized Stocks, Automation
```

## Links

| Button | Link |
|---|---|
| GitHub Repo | `https://github.com/Stella112/karryr` |
| Website | `https://karryr.vercel.app` |
| Video | your YouTube / Loom link for `video/out/karryr-demo.mp4` (2:47) |

The project URL field at the top (`https://your-project.com`): `https://karryr.vercel.app`

## Description (paste into the editor; it accepts Markdown)

```markdown
# KARRYR: your shares, paid wherever they are

**Track: Set It and Forget It.** Tell KARRYR once what your dividends should do. After that, every payday on every chain runs by itself on Reactive Network: no keeper, no server, no button.

**Live app:** https://karryr.vercel.app · **Code:** https://github.com/Stella112/karryr · **Proof of every claim, with tx hashes:** https://github.com/Stella112/karryr/blob/master/docs/CLAIMS.md

![KARRYR](https://raw.githubusercontent.com/Stella112/karryr/master/docs/img/landing.png)

## The problem

You own a tokenized stock. The moment you use it (lend it, put it in a pool or a vault, bridge it), the dividend goes to whatever contract holds your tokens, not to you. A transfer that is mid-bridge on the record date is counted on neither chain. And on split day, a lending market that sees the price drop 90% can liquidate you for nothing. Today's fixes hurt users: some lending vaults freeze every action, even repaying debt, for 24 hours around a corporate action.

## The solution: set it and forget it

1. **Set one standing instruction**: when a dividend arrives, on any chain, repay my loan, reinvest, save, or send it to my cold wallet.
2. **Forget it.** On every record date KARRYR works out what each person is really owed (including shares in flight, in loans, in vaults, in vesting and in gift links), pays them, and runs their instruction. Reactive cron wakes it up; nobody presses anything.

**Live on testnet:** Bob's 50 kUSD dividend landed on Unichain at 15:59:34 and repaid his real Aave v3 debt on Base at 15:59:35. He signed nothing. Ivy's dividend reinvested 30 kUSD and saved 20 kUSD in one transaction.

## What every holder gets

- **Bridge any time.** Alice moved 100 shares from Base to Unichain 7 s before the record date. A normal snapshot pays her $0; KARRYR paid her 50 kUSD on Unichain.
- **Use your shares in DeFi and keep the dividend.** Loan collateral pays the borrower, not the lending pool. A vault pays its depositors pro rata and the vault contract gets 0. Unvested grants pay the grantee. Selling after the record date keeps your claim; the buyer gets none.
- **Safe splits.** A 10-for-1 split pauses both chains, rescales every loan, price and order, and resumes only when every chain confirms. In the live run a naive market liquidated Chidi; KARRYR's market did not.
- **Fair dividend day.** Pools reprice at the record date (100 → 99.50 kUSD), so nobody trades against you.
- **Safe to forget: the drain guard.** Every payment is announced just before money moves. If money leaves a payout contract with no payment behind it, KARRYR freezes payouts on every chain. Live drill: a deliberately vulnerable vault on Base was drained; Base payouts froze 1 s later and Unichain 2 s later. Nobody's funds are moved; the issuer releases after review.
- **Never stuck.** If a Reactive contract runs out of funds and misses events, anyone can replay them from the dashboard; the next dividend is still correct.
- **Aave borrowers, no stock needed:** lock a fixed rate; Reactive computes the Aave index and settles each period.

![Dashboard](https://raw.githubusercontent.com/Stella112/karryr/master/docs/img/dashboard.png)

## How it uses Reactive Omni

Every step is an event on one chain, a reaction on Reactive Lasna and a callback (`requestCallbackV_1_0`) to the other chain, each with its own transaction hash. Four reactive contracts per stock:

| Reactive contract | What it does |
|---|---|
| **KarryrRegister** | The official books for every chain, built from events. Cron runs record dates and paydays. Mints bridged shares, funds and pays each chain's dividend, runs splits. |
| **KarryrMandateAgent** | Runs standing instructions across chains: a dividend on Unichain repays a loan on Base, paid exactly once (refunded if the destination never executes). |
| **KarryrWatchdog** | Re-sends any command not confirmed within 90 s, with more gas each time. |
| **KarryrGuard** | Watches the dividend cash on every chain and freezes payouts everywhere on a drain. |

Safety checks built in: the books always balance (supply on Base + supply on Unichain + in transit = total issued), and each chain's payout contract re-checks the snapshot against its own timestamped records before paying. One mismatch and nothing is paid.

Measured live over 25 transfers: an event on Base reaches Lasna in 0–1 s, and the callback reaches Unichain about 3 s later.

## Proven live (Base Sepolia, Unichain Sepolia, Reactive Lasna)

| What | Result |
|---|---|
| Five people, one record date (mid-bridge, loan, vesting, gift link, split) | 1,320 / 1,320 kUSD paid with no user action; 10-for-1 split completed on both chains; books balance |
| Cross-chain standing instruction | Unichain dividend → Aave debt repaid on Base 1 s later |
| Drain drill | Payouts frozen on Base +1 s and Unichain +2 s; a payout attempt reverted `Frozen()`; released after review |
| Tests | 149 / 149 Foundry tests pass |

Every claim maps to a test and a transaction: https://github.com/Stella112/karryr/blob/master/docs/CLAIMS.md

## Tech stack

Solidity 0.8.29 and Foundry (Reactive Network contracts on Lasna, plus contracts on Base Sepolia and Unichain Sepolia), Reactive Omni callbacks and cron, Aave v3 (Base Sepolia), Next.js and wagmi/viem (any EIP-6963 wallet), Python scripts that record every transaction into `evidence/`.

## Honest limits

Testnets and test tokens only. KARRYR needs the stock token to be issued through it (a company sets it up once; holders just hold). Each Reactive contract must stay funded with REACT; the Watchdog raises a funding alarm, and missed events can be recovered by anyone.
```

## Team Info / Contact Info

Your own details; nothing to copy from here.

---

# Organizer questions (submission step)

## Deployed contract addresses, and which network (Reactive mainnet or Lasna)?

```
Reactive Lasna testnet (not mainnet), with Base Sepolia and Unichain Sepolia as the origin/destination chains. Current stack (kGOOG, the one with every feature incl. the drain guard):

Reactive Lasna (reactive contracts)
- KarryrRegister: 0x175790133756B54EeBa79bD39b8428B19f908AE5
- KarryrWatchdog: 0xbBFF069ED6cf0717A3BEED1305351755C5a065DC
- KarryrGuard: 0xC6a4Ba3378C0E312713FbD36b6cc316D5DA91599
- KarryrMandateAgent (cross-chain standing instructions): 0x89DF0677426ea1A879e5bb11D4DEbA4ce80b8116

Base Sepolia
- Control (callback receiver): 0x8CafF31bd43C994AE115a250bAC41570084F252C
- Stock token: 0x7Aa70D9125DE8c6B2e5809F93a207775E29cfED6
- Bridge: 0x3C615Cf13876a770e81fC3fc10FF4EA17220D53c
- Payout: 0x956f58D194906C9c7e0cfAa4d3f61F22b4605085
- Mandates (Aave repay / reinvest / save): 0xDd2466D6FEFe08192F79049AB12FBdb8D5A7d6fE
- Guard gate: 0x41e7Fa4e57c0306cD5e7A5881579Cf42eF5bA185

Unichain Sepolia
- Control: 0x78d0320d048e299499975d59D6f1498D58792730
- Stock token: 0x0036D527D2B0b9CD4777dc0907a90d3F00AB100c
- Bridge: 0x8524d9dD8B137Ec4357983071f1aF34cA66E855B
- Payout: 0x76c722Aeb9E40ADD997A76B2E671cB340eCBa5cF
- Guard gate: 0xa82b80039A2770f7Fff691f157240a02A3D27143

Six stocks are deployed (kAAPL, kMSFT, kNVDA, kTSLA, kAMZN, kGOOG). Every address, with its deploy tx: https://github.com/Stella112/karryr/blob/master/docs/VERIFIED_ADDRESSES.md
```

## Transaction hashes showing the full loop, from origin event to callback.

```
1) Bridge: origin event on Base → reaction on Lasna → callback on Unichain
- Origin (Base Sepolia, burn 100 shares): 0xe34f3f768671a46ab45175457e1306a37e650c93abd6d6a27b87388281ef59b5
- Reaction (Lasna, Register requests the mint): 0x94052bc01ca3cc50f30b707e512fb61454880c8ce925f3147cb2093414d3495b
- Callback (Unichain Sepolia, shares minted): 0x0ae34a92ff0763e00c0a8d335314f0850afd484366cd39869177cc277d460861

2) Set it and forget it: a dividend on Unichain repays the holder's Aave debt on Base (no user action)
- Origin (Unichain, dividend reserved for the standing instruction): 0x7634f6b0ff74880d4bdb3fa8f0e374a746db926c50287c2092366d91e0c5c3b4
- Reactions (Lasna, MandateAgent): 0x3c76125921cd4e1d2fc2784f4557c05319b372bf747e7157c199ee95fa05aa00, 0x67fb40bd69c29f5198ad6b03497c035467b0db5de3bcef7a3e106544690a3570
- Callback (Base, Aave v3 debt repaid, 1 s after the origin): 0xa60d58a8d5e1fcc6549f2c95c0c6f35cf7c6e48719f72395ea95d3735520a20f
- Closing callback (Unichain, reservation consumed): 0x6d615f938a310cbf429e3b250f5c9c4f3cdd807ff652084b9f65ee1222d33b0f

3) Drain guard: exploit on Base → KarryrGuard on Lasna → freeze callbacks on both chains
- Origin (Base, 5,000 kUSD drained from a deliberately vulnerable vault): 0x421a737561d14fddfc68481c991480c583657cfe23b46000c0f53c987182a07f
- Callback (Base, payouts frozen, +1 s): 0x407e7e72edb229eb0235d2ba80a03014d6b26a8523a618986ef24b41ecabd812
- Callback (Unichain, payouts frozen, +2 s): 0x9a1b14feb698b12ece29769c64e2b56baead3edbcfacecc7cf202677f7a9328d

Every claim mapped to its transactions: https://github.com/Stella112/karryr/blob/master/docs/CLAIMS.md
```

## For Every Second Counts: what full-loop latency did you measure, and how?

```
(KARRYR is entered in Set It and Forget It, but we measured it anyway.)

25 complete Base → Unichain bridge transfers on the live deployment, each split into hops using block timestamps of the three chains (origin, reaction, callback):
- Origin event on Base → reaction on Lasna: p50 0 s, p95 1 s
- Reaction on Lasna → callback executed on Unichain: p50 3 s, p95 3.8 s, max 4 s
- End to end: p50 38 s, but that includes a deliberate 30 s safety delay we configure before minting; without it, p50 8 s, max 13 s (the rest is Cron10 tick granularity).

Method: a script (contracts/script/latency) sends the transfers, then reads the Base Burn, Lasna TransferQueued / MintRequested and Unichain BridgeMint events and subtracts block timestamps. Clock bias of each chain against the machine was sampled before and after (within ±1.6 s); block timestamps are whole seconds. Cross-chain freezes in the drain drill landed 1 s (Base) and 2 s (Unichain) after the exploit. Full table: https://github.com/Stella112/karryr/blob/master/docs/JUDGE.md#latency
```

## What was the hardest part of building with Reactive?

```
Keeping reactive contracts funded. A contract that runs out of lREACT goes into debt and Reactive stops delivering its events; with Cron10 ticking every 10 s an always-on contract burns lREACT even when idle. We lost a dividend for hours this way before we learned to budget deposits per reaction and watch reserves/debt on the system contract. We then built for it: a Watchdog that re-sends any unconfirmed command with more gas, a funding alarm, and recovery functions that let anyone replay events missed while a contract was out of funds.

Callback gas was the second: callbacks pass through a proxy with ~180k gas of overhead, so a mint at 300k ran out of gas; we sized every callback with tests and keep every react() under the 700k budget. And because each callback receiver accepts one reactive sender, the drain guard needed its own gate contract on each chain.
```

## Was this your first time building with Reactive? Your first smart contract? / How did you hear about the buildathon?

Your own answers.
