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
