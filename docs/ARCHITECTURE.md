# KARRYR architecture

Three chains: **Base Sepolia** (issuer chain, 84532), **Unichain Sepolia** (1301), **Reactive Lasna** (5318007).
Reactive Omni only: reactive contracts inherit `AbstractReactive` (react() callable only by SYSTEM), destinations
inherit `AbstractCallback` (callbacks accepted only from the callback proxy, with the reactive contract's address as
`rvm`), callbacks are requested with `requestCallbackV_1_0`. Current addresses: `docs/VERIFIED_ADDRESSES.md`.

## Contract map

| Layer | Contract | Chain(s) | Role |
|---|---|---|---|
| Record | **KarryrRegister** | Lasna | The official cross-chain record: supply and holder mirror, bridge queue, dividend and split state machines, custody attribution, KARRYR Proof invariants, all commands |
| Recovery | **KarryrWatchdog** | Lasna | Re-sends unacknowledged commands through the Register with stepped gas; Stuck after 3 attempts |
| Command bus | **KarryrControl** | Base, Unichain | Single callback receiver per chain: dedupes by commandId, enforces split step order, forwards to targets, emits Ack |
| Token | **KarryrStock** (kAAPL) | Base, Unichain | Raw balances + multiplier (display = raw × multiplier); timestamped balance/supply checkpoints; split pause/multiplier hooks |
| Bridge | **KarryrBridge** | Base, Unichain | Burn on source (BridgeBurn), mint on destination by callback after the configured delay (BridgeMint) |
| Cash | **kUSD** (demo, 6 dp) | Base, Unichain | Dividend currency |
| Payout | **KarryrPayout** | Base, Unichain | Re-verifies the snapshot, earmarks, sets entitlements (KARRYR Claims), pays (payAll by command, claim, pushPay), routes to Mandates / held custodians |
| Rights | **KarryrLending** | Base, Unichain | Lending market: depositors' collateral attributed to them (Deposited/Withdrawn, custodyRawAt); split hooks |
| Rights | **KarryrVesting**, **KarryrClaimLink**, **KarryrVault** | Base | Rights adapters emitting Custody(beneficiary, amountRaw, kind, time); claim-link dividends held until claimed |
| Issuer | **KarryrIssuer** | Base | declareDividend / declareSplit / abortSplit (events only) |
| Mandates | **KarryrMandates** + KarryrUsdRouter (demo 1:1) | Base | Repay Aave v3 (`IPool.repay`), reinvest via KarryrPool, savings |
| Sync targets | KarryrPool, KarryrOrders, KarryrAlerts (demos) | Base | Rescaled on split; pool price drops at the ex-date |
| Control | NaiveLending (control market, not KARRYR) | Base | Shows what a split does to a market that ignores it |
| P2 | KarryrRateSwap + **KarryrRateAgent** | Base + Lasna | Fixed-rate lock on Aave USDC debt; the agent computes the index from ReserveDataUpdated and settles each period |
| P2 | KarryrCashNet + **KarryrNetAgent** | Base, Unichain + Lasna | Cross-chain cash netting: only the difference draws on a chain's float |
| Mandates | KarryrMandateRelay + **KarryrMandateAgent** + KarryrMandateInbox | Unichain + Lasna + Base | Cross-chain mandates: a dividend on one chain runs the holder's mandate (e.g. Aave repay) on the other |
| Rights | **KarryrEscrow** | Base | Escrowed shares: income follows the agreement (depositor or beneficiary) |
| Sync | **KarryrOptions** | Base, Unichain | Covered calls rescaled on a split (amount × num/den, strike × den/num) |

## Subscriptions

**KarryrRegister** (19 at deploy + 1 per Rights adapter + Cron10 when needed):
- per chain: Stock `Issued`, `RawTransfer`; Bridge `BridgeBurn`, `BridgeMint`; Control `Ack`; Payout `Paid`; Lending `Deposited`, `Withdrawn`
- Base issuer: `DividendDeclared`, `SplitDeclared`, `SplitAborted`
- each Rights adapter (addCustodian): `Custody`
- Cron10 (emitter 0x…fffFfF on Lasna) only while a transfer is queued, a dividend is armed or waiting to pay, or a split is active

**KarryrWatchdog:** the Register's `MintRequested`, `FundRequested`, `PayRequested`, `SplitRequested`, `ExDividendRequested`
(Lasna events, chainId = Lasna) and both Controls' `Ack`; Cron10 only while commands are pending.

**KarryrRateAgent:** Aave `ReserveDataUpdated` (topic1 = USDC reserve) on Base; the swap's `SwapStarted`, `Settled`, `SwapClosed`; Cron10 while a swap is live.

**KarryrNetAgent:** `CashRequested` and `BatchSettled` on both chains; Cron10 while requests are pending or a batch is open.

All unused topics use `REACTIVE_IGNORE`.

## Commands

Every command has a deterministic `commandId` (`keccak256(kind, ids…)`), is executed at most once by KarryrControl,
and is acknowledged by `Ack(commandId, chainId)` — re-sent commands are re-acked, never re-executed.

| Command | Sent when | Target | Gas |
|---|---|---|---|
| `bridgeMint` | transfer burned + delay elapsed (cron) | destination Control → Bridge | 600k |
| `dividendFund` | cut: record time + 60 s (cron) | each Control → Payout.fundAndSet | 2M |
| `dividendPay` | pay time + 60 s (cron) | each Control → Payout.payAll | 9M |
| `exDividend` | first tick at/after the record time (cut has priority) | Base Control → Pool | 400k |
| `splitPrepare / splitCommit / splitResume` | prepare 30 s before effective; commit at effective; resume after both commit acks | each Control → Stock + split targets | 1.5M |

## State machines

**Dividend** (Register `divs[id].state`): `ARMED` (declared; cron on; snapshot-on-write active) → at record time + 60 s
the **cut**: holder/supply/total snapshots, custody attribution, in-transit credits; `Invariant` and
`DividendBalance` emitted; any failure → `FAILED` (no command) → `FUNDING` (fund command per chain) → both Acks →
`OPEN` → pay-time command → first `Paid` → `PAYING` → all allocated paid → `CLOSED`.

**Split** (Register `splits[id].state`): `DECLARED` → (effective − 30 s) `PREPARING` (pause on both) → both Acks →
`PREPARED` → (effective) `COMMITTING` (multiplier × num/den, rescale every target) → both Acks → `RESUMING` → both
Acks → `DONE`. Abort: from DECLARED → `ABORTED`; from PREPARING/PREPARED → resume without commit → `ABORTED`; after
commit → refused (forward-only). One corporate action at a time.

**Bridge transfer:** burn seen → queued (`TransferQueued`) → after the delay `MintRequested` → mint seen → done; in
transit = burned and not yet minted.

**KARRYR Proof:** `supply(Base) + supply(Unichain) + inTransit = totalIssued` (each term ≥ 0) and
`total = allocated + withheld + residual` (residual ∈ [0, entries + 2] from per-entry rounding).

## Failure handling

| Failure | Handling |
|---|---|
| Lost / failed callback | No Ack → Watchdog re-sends after 90 s at 1.5× then 2× the command's base gas (cap 10M); Stuck after 3 attempts; the action never opens |
| Duplicate delivery | Control dedupes by commandId and re-acks; Payout is idempotent per action; Register dedupes logs by (chain, tx, logIndex) |
| Out-of-order events | Snapshot-on-write keys on each event's origin timestamp, so arrival order does not change the cut |
| Missing event | Invariant fails at the cut → FAILED, no fund command; a stale Register mirror is caught on the destination (Payout re-verification) → no Ack |
| Split step out of order | Control reverts it (no Ack); a late prepare after resume can never re-pause |
| Mandate leg fails (no debt, router short, Aave paused, pool paused) | That leg rolls back; its kUSD goes to the holder's wallet; other holders unaffected |
| Reactive contract out of lREACT | Reactive **drops** the events emitted meanwhile (observed live). Recovery, permissionless: `KarryrBridge.replayBurn/replayMint` re-emit stored transfers (the Register is idempotent per transferId); `KarryrStock.syncSupply/syncHolder` emit absolute values the Register adopts, skipping older deltas already included. `script/recovery/recover.py` finds and recovers every missed bridge event, then resyncs. A missed issuance still shows as an invariant failure |
| Gas | Every react() path measured under 700k in tests; per-tick caps (watchdog 8, rate agent 4, net agent 10 per side) |

## Cross-chain mandate settlement

`AVAILABLE → RESERVED → DESTINATION FUNDED → EXECUTED → CONFIRMED → CONSUMED`, as built:

| Description state | Where | Built as |
|---|---|---|
| AVAILABLE | source Payout | entitlement set at the cut |
| RESERVED | source chain | `KarryrPayout._pay` moves the cash into `KarryrMandateRelay.reserve` — it can no longer be claimed locally (`Reserved`) |
| DESTINATION FUNDED | Lasna → destination | `KarryrMandateAgent` requests `KarryrMandateInbox.execute`, paid from the inbox's pre-funded float |
| EXECUTED | destination | the inbox hands the cash to `KarryrMandates.execute` (Aave repay / reinvest / savings) and emits `Executed` |
| CONFIRMED → CONSUMED | Lasna → source | the agent requests `relay.consume`; the reserved cash joins the source float (`Consumed`) |
| (failure) | both | after 3 failed executes the agent requests `inbox.void` first, and only after `Voided` requests `relay.cancel`, which pays the holder's wallet — a reference is paid exactly once |

## Description state names → code

| Description | Code |
|---|---|
| Dividend DECLARED → ARMED → CUT → FUNDING → OPEN → PAYING → CLOSED | `ARMED`(1) → cut inside the cron reaction → `FUNDING`(2) → `OPEN`(3) → `PAYING`(4) → `CLOSED`(5) |
| HALTED (reconciliation problem) | `FAILED`(6) at the cut (invariant or capacity), or a fund command refused by a Payout (no Ack, stays `FUNDING`) |
| GAVE_UP (retries exhausted) | Watchdog `Stuck(commandId)` |
| Split DECLARED → PREPARE → PREPARED → COMMIT → COMMITTED → RESUME → COMPLETED | `S_DECLARED` → `S_PREPARING` → `S_PREPARED` → `S_COMMITTING` → (commit acks) → `S_RESUMING` → `S_DONE`; abort: `S_ABORTING` → `S_ABORTED` |
| Fixed-rate CREATED → MATCHED → ACTIVE → … → MATURED / CLOSED | `OPEN`(1, created) → `LIVE`(2, matched and active) → `CLOSED`(3, matured) or `UNWOUND`(4, margin not met) |
| Netting OBLIGATIONS REGISTERED → RECONCILED → NET RESERVED → SETTLING → CONFIRMED → CLOSED | `CashRequested` (escrowed) → agent batch (`Netted`) → per-chain `settle` → `BatchSettled` on both → batch closed |

## Funding and recovery

The Watchdog keeps a slow tick (Cron100) always on and checks `SYSTEM.debt(register)`: `FundingAlarm` when the Register
goes into debt (Reactive drops its events from then on), `OutageEnded(from, to)` when it is funded again — the window to
recover. Recovery is permissionless: `KarryrBridge.replayBurn/replayMint`, `KarryrStock.syncSupply/syncHolder`, or
`contracts/script/recovery/recover.py`.

## Limits

- Multi-asset: one Register (and its full stack) per asset, listed in `KarryrAssetRegistry` on Base (0x40Cb3e7933623a9c1F8ff47B641470b05f95Cf84: kAAPL from deploy-phase12, kMSFT from deploy-asset-kmsft, kNVDA from deploy-asset-knvda, kTSLA from deploy-asset-ktsla, kAMZN from deploy-asset-kamzn). A single Register holding many assets does not fit the 24,576-byte contract limit, so each asset gets its own; the app switches between them with `?asset=`.
  24,470 B) and would need splitting into per-asset registers — planned, not built.
- Dynamic subscriptions: custodians (`addCustodian`) and scheduled ticks are added and removed at runtime; there are no
  per-mandate subscriptions (mandates execute on payment, so the Register does not need to watch them).
- Per dividend: at most 16 holders and 20 beneficiaries per chain (gas budget).
