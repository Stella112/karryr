# Build log

## 2026-11-30 — Phase 0 start
- Repo initialised at `karryr/`; Foundry project in `contracts/`, solc 0.8.29.
- Submodules: reactive-lib-omni, openzeppelin-contracts; forge-std via `forge init`.
- Read reactive-lib-omni: `AbstractReactive` (SYSTEM, REACTIVE_IGNORE, `onlySystem`), `AbstractCallback` (immutable `_CALLBACK_SENDER`, `onlyCallbackSender(addr)`), `AbstractPayer` (`pay`, `_coverDebt`, `onlyServiceProvider`), `ISystemContract.requestCallbackV_1_0(CallbackConfiguration_V_1_0{chainId,recipient,gasLimit,payload})`, `subscribe/unsubscribe`.
- Findings:
  - `_CALLBACK_SENDER` is immutable, no setter → destination contracts need the Register's Lasna address precomputed from deployer nonce (deploy order option 2).
  - Library does **not** define cron topics or a cron emitter address → blocked on that until sourced (docs or on-chain logs).
  - Library has no `depositTo`; funding = plain transfer to contract (`receive`) + `_coverDebt`. `depositTo` on SYSTEM UNVERIFIED.
- Verified all section-3 addresses and RPC chain ids (see VERIFIED_ADDRESSES.md). Aave USDC reserve active and borrowable.
- Pending for gate: probe reactive contract (Base event → Unichain callback), Lasna self-callback probe, max callback gas probe. Needs funded deployer key in `.env`.

## 2026-11-30 — Cron and funding facts
- Read dev.reactive.network (reactive-contracts, economy, reactive-mainnet). Cron topics + emitter 0x…fffFfF recorded; Cron1/10/100 confirmed on Lasna by log counts over 300 blocks (sample Cron10 tx 0x502cca8dc7b1a86e03e5922738ecda305972595f07d75e95cdc39f4a807c55c8, block 9631090). Cron1000/10000 docs-only.
- `depositTo` lives on SYSTEM per docs, so the earlier "no depositTo" note was about the library only. Faucet addresses recorded (docs only).
- Remaining Phase 0 blocker: funded deployer key in `.env` for the probe.

## 2026-11-30 — Deployer key
- Generated a fresh testnet-only deployer key with `cast wallet new`, written to `.env` (git-ignored, never printed). Address in `.env` as DEPLOYER_ADDRESS.

## 2026-11-30 — Funding
- Faucet request 0.15 Sepolia ETH → lREACT: tx 0xe697b1e4bcbfdd9467e41fbed10c66a3d02e65561c9e584354029a08d4a8dfef (Sepolia block 12245681, status 1). Lasna balance after: 15.750000000000000000 lREACT.

## 2026-11-30 — Phase 0 probe (gate)
- Contracts: `src/probe/ProbeOrigin|ProbeDest|ProbeReactive.sol`; tests `test/Probe.t.sol` with `MockSystem` etched at SYSTEM: 7/7 pass.
- Deploy order validated: destination deployed with the precomputed Lasna reactive address (nonce 0), read back via `_CALLBACK_SENDER`.
- **Full loop live** (run file `evidence/probe-runs.jsonl`, script `contracts/script/probe-ping.sh`):
  - origin  0xfad5daf2855ff0f5dba60a99e1b3bdb28ce20ce295edb9d90f21348992813682 (Base, ts 1796070192)
  - reactive 0xee54a847a205cccc36bc189f455397126fa9bae360df1e57d6b7b66e6f313629 (Lasna, ts 1796070192)
  - callback 0xb551ff6124eddfbad8eece6dd7076d7977e8028f0df357a518eade21df45c90c (Unichain, ts 1796070195) → ~3 s end to end (block clocks, 1 s resolution).
- **Lasna self-callback: NOT delivered** (id 2, reaction 0x2f2200b2…f2ea, no SelfPong after 90 s, `selfPongs()`=0). Matches the brief's warning: design will not depend on self-callbacks.
- **Callback gas:** 200k, 1M, 3M, 5M, 10M all delivered; tx gasLimit equals the requested limit (checked 200k and 10M). Callbacks go to the proxy (tx `to` = Unichain proxy). 10M is the largest tested, higher not probed.
- After 6 reactions + 5 callbacks: Lasna debt 0, Unichain proxy debt 0; dest spent ~0.0000007 ETH.
- Gate: forge build clean ✅, probe hashes recorded ✅, VERIFIED_ADDRESSES complete ✅ (Cron1000/10000 and faucet bytecode on Base marked docs-only).

## 2026-11-30 — Phase 1: token + bridge (gate PASSED)
**Design decisions (deviations from the brief's literal shapes, with reasons):**
- Register mirrors supply from `Issued` / `BridgeBurn` / `BridgeMint` only, not from ERC-20 `Transfer`. Each bridge event moves supply and in-transit in one reaction, so the invariant holds after every reaction instead of between two logs of one tx.
- Supply / inTransit / total are `int256`. Out-of-order or missing events give a failed invariant rather than a reverted (lost) reaction.
- `invariantHolds` also requires every term >= 0. Found by test: a missed `Issued` cancels out in the sum (-40 + 40 = 0) and would pass conservation alone.
- `Invariant` event has an extra `bool holds` field.
- `KarryrBridge.mint(address,…)` is called by `KarryrControl.bridgeMint(rvm, commandId, …)`; Control is the only AbstractCallback contract per chain. Control dedupes by commandId and re-acks duplicates. Epoch/seq ordering is deferred to Phase 6 (splits), where order matters; mints are order-independent.
- KarryrStock emits a `RawTransfer` event alongside `Transfer` for exact raw accounting later.
- Cron10 is subscribed from `react()` only while transfers wait; it unsubscribes when the queue drains. Runtime subscribe/unsubscribe is **confirmed live** (mint requested 31 s after burn, `cronOn` false afterwards).
- `MAX_PER_TICK` = 6: test-measured register work plus 60k per callback (live probe bound: whole 1-callback reaction used 97,541 gas) gives about 583k for a full tick, under the 700k budget.
**Tests:** 23/23 pass (Probe 7, Phase1 16): duplicate logs, out-of-order mint-before-burn, missing Issued → invariant false, cron batching and resubscribe, guards.
**Deploy issues:** forge `--json` output parsing failed twice (orphan Controls, harmless). Lasna rejected the 5M-gas deploy: `tx fee (1.00 ether) exceeds the configured cap`. Fixed with `--legacy --gas-price 110gwei` (script updated).
**Live gate run** (`evidence/phase1-bridge-1796071470.json`, script `contracts/script/scenario/phase1-bridge.sh`):
- issue 1000 kAAPL Base: 0xda6654b6c8ffe91f2691514c0496e1ca5cc9dbdbb180a65bc28f6f0f74a4a240
- origin burn 100 (Base, ts 1796071470): 0xe34f3f768671a46ab45175457e1306a37e650c93abd6d6a27b87388281ef59b5
- reactive mint request (Lasna, ts 1796071501, +31 s): 0x94052bc01ca3cc50f30b707e512fb61454880c8ce925f3147cb2093414d3495b
- callback mint + Ack (Unichain, ts 1796071504, +34 s): 0x0ae34a92ff0763e00c0a8d335314f0850afd484366cd39869177cc277d460861
- Ledger samples: t+9 s and t+24 s base 900 / uni 0 / inTransit 100 / total 1000 holds=true; t+42 s base 900 / uni 100 / inTransit 0 holds=true. Real chain rawTotalSupply: Base 900e18, Unichain 100e18 = mirror.
- After: cronOn=false, Register debt 0, Unichain Control debt 0.

## 2026-11-30 — Phase 2: Record Date + Proof (gate PASSED on v2)
**Design (logged before coding):**
- Point-in-time balances by snapshot-on-write: while a dividend is ARMED, the first event dated after the record time that touches a holder / a chain's supply / total issuance stores the pre-event value. Stock events now carry the origin `block.timestamp` (`Issued`, `RawTransfer`).
- In transit at the record time = burned <= rt and (unminted, or minted > rt) → credited to the recipient on the destination chain.
- Cash: issuer pre-deposits kUSD in each chain's KarryrPayout (reserve, 1M kUSD each); the fund command earmarks exactly that chain's share. No cross-chain cash movement (P2 netting is later).
- One ARMED dividend at a time; a dividend whose record time has already passed on Lasna is rejected. Max 24 holders per chain at the cut (demo scale; gas).
- States: ARMED → FUNDING (cut + fund commands) → OPEN (both Acks) → PAYING → CLOSED; FAILED if a Lasna-side invariant fails (no fund commands).
**Finding (test):** a missed holder-to-holder transfer leaves the Register self-consistent (supply = holder sum), so Lasna cannot detect it. Fix, per the brief's "re-verify on the destination": KarryrStock keeps timestamped balance and supply checkpoints; KarryrPayout checks every holder's raw amount against `rawBalanceAt(holder, rt)`, the holder sum against `rawTotalSupplyAt(rt)`, and each credit against the bridge's mint record. Any mismatch reverts: no Ack, the action never opens.
**Deviations:** `fund` + `setEntitlements` are one call (`fundAndSet`, data passed as one ABI blob via `Control.dividendFund`). `KarryrBridge.minted` is now a view over a `mints` record (recipient, amount, time). Solidity `via_ir` + optimizer enabled (stack depth).
**Tests:** 38/38 (Probe 7, Phase1 16, Phase2 15): matrix 1-6, rounding residual, second dividend rejected, sell-after-rt keeps entitlement, payout guards, insufficient reserve → no Ack, cut gas estimate 404k (< 700k).
**Live run v1 (Register 0x9b9F…):** dividend correct and paid once (alice 250, carol 100, bob 150 kUSD; second push paid 0; Invariant + DividendBalance hold; CLOSED). **But Bob's bridge mint was lost**: tx 0xbc14649f1369c104b120753830734f72c23867ce9af503d79465b9d9d6eaf8e2 on Unichain, proxy tx status success, inner `mintRaw` OutOfGas — with a 300k callback limit the proxy forwarded only ~119k (checkpoints raised mint cost to ~130k). Tests missed it because the harness forwarded the full limit.
- Fix: `MINT_GAS` 600k; harness now subtracts a measured 181k proxy overhead; regression confirmed (300k fails in harness, 600k passes). Redeployed everything as v2 (callback sender is immutable). Deploy script now aborts on a failed create; Unichain public RPC nonce lag handled with retries.
- v1 evidence kept as `evidence/phase2-dividend-v1-1796077095.json`; 300 kAAPL remain in transit on v1 permanently (no resend path until the Phase 5 watchdog).
**Live gate run v2** (`evidence/phase2-dividend-1796077722.json`, script `contracts/script/scenario/phase2-dividend.sh`): action 1, 0.5 kUSD/share, rt 1796077722.
- issue 1000 → alice: 0xa11d1cd08114984241efa5cc007c1bc38bcf22db3e2a6fcaa8d5de9dbefa5af6; 200 → carol: 0x31a04aeb58851f51545cc311b0dbab2d9f12e09b58a2c900ed6c589ca2006f93
- declare: 0x24a7393aa16de95db92e5389002c0f333536ebabc1424d192bd4218a9f5c0592
- bridge 300 → bob, burn at rt-9: 0x33cf192ca1be87de93f305d98c5088140e4cb400a904a73dd5609ee320f1ffda; mint on Unichain at rt+27: 0x62ec394e00bdc2291716b9e38d96b35f9b837febab3cb222a24d9e9d58c5db11
- cut on Lasna (Invariant + DividendBalance + 2 fund requests): 0x0c69663aa8575de4e0a907bfdc24d9a3ec4b60d6e2802f9a443b0d20629193f7 — base 700, uni 0, inTransit 300, total 1000, holds=true; total 500 = allocated 500 + withheld 0 + residual 0
- entitlements: alice 250 kUSD (Base), carol 100 (Base), bob 150 (Unichain), bob on Base 0
- pay: Base 0x9b302c7c5367030c1e00bfa5c0fa1728ab393d2b399ad0129291153ce906b560 (2 Paid), Unichain 0xb0d09e4619809efd4a8043ddf6b2a55af5951fb9bd6fe70790a5f089ef658b4e (1 Paid); second pushes 0xd98b3219…31f9a / 0x14b1aacd…24d5 emitted 0 Paid
- Register states 1→2→3→4→5 (CLOSED); after: cronOn=false, debt 0, live invariant holds, mirror supply = chain supply (700 / 300).
**Funds:** Unichain deployer 0.0017 ETH (low), Lasna deployer 1.68 lREACT, Base 0.095 ETH.

## 2026-12-02 — Funding top-up
- Maris funded Ethereum Sepolia (0.1) and Unichain Sepolia (deployer now 0.0117 ETH).
- Faucet request 0.08 Sepolia ETH → 8 lREACT: tx 0xe8874262cd6e7c40cbfda6b93b6ecfa79b99af7d76b1cb6e78c115064761249d. Lasna deployer now 9.68 lREACT.
- Base Sepolia faucet 0x2afaFD298b23b62760711756088F75B7409f5967 has code (1534 bytes) but different bytecode from the Sepolia faucet; not used.

## 2026-12-02 — Phase 3: KARRYR Rights (loan collateral)
**Built:** `KarryrLending` (deposit/withdraw/borrow/repay/liquidate, LTV 50%, liq threshold 80%, collateral checkpoints, `ICustody.custodyRawAt`). Register subscribes to `Deposited`/`Withdrawn` (17 subs), mirrors custody per (chain, custodian, user) with snapshot-on-write, and cuts custodian balances into (custodian → depositor) entries; unattributed custodian tokens are withheld. Payout re-verifies every custody entry against `custodyRawAt(ben, rt)`, attributed ≤ custodian balance, withheld matches, supply matches. A custodian is never paid. `KarryrStock.transferRawFrom` added.
**Cap:** 20 entries per chain (direct + custody). Cut estimate 644k at 20 entries (691k at 24 judged too close to the 700k budget).
**Tests:** 48/48 (Probe 7, Phase1 16, Phase2 15, Phase3 10): matrix 8, deposit/withdraw/liquidation after rt, unattributed → withheld, custodian with no depositors, payout rejects wrong attribution, Register never sends custodian as direct holder.
**Deploy v3** (`evidence/deploy-phase3.json`, `contracts/script/deploy-phase3.sh`): Register 0xBa8806299759fA5071c35C30C71fC4c16D1dBB63 tx 0x683860c296d26a12e0e9266d8a06ca7546657c71aef7ace23eef7269a5bcd64d. First run hit Unichain nonce lag after Base finished; script gained retries + `RESUME_BASE` and resumed with the same Base side (one orphan Unichain Control).
**Live gate** (`evidence/phase3-collateral-1796251301.json`, `contracts/script/scenario/phase3-collateral.sh`): action 1, 0.5 kUSD/share, rt 1796251301. Bob = fresh wallet 0x5F7Bca52052153B0680E481881F59a12Dfc3FF84 (key in memory only, never written).
- gas → bob 0x4bf77fb4a521b586e512e193889117bf79ef520fbeeeafde9b4c2d034334509e; issue 1000 → alice 0x0b72a518f9689f659c9734b72dec32b9359b94902600b1f746dc604a74b420e5; 100 → bob 0x2afa38d54adf0237271355c30c0d92a0ac82397fee992ef73dca36cd7461475b
- bob approve 0xcf9eaf9aadb61c748c67de35ff2bb4f49132cfda48976e43c120aebaefa88177; deposit 60 0xc01d586f4490cb869276a9204c26418aadaa3b9d42d00e304b6fdb6b311439e6; borrow 1000 kUSD 0x6173326ba68d3a48fa1144f7f8d468498f3116d6f5f61baf37fe95f6eab656f5
- declare 0x1ba038f1de211977e7125d38947a2bb26d087d1ea657edd7311d94b9d0ba022a; at declare: lending holds 60, bob wallet 40, lending record bob collateral 60; Register custody mirror bob = 60
- cut on Lasna 0x7bd469b5e9178f47bfcc4354c6e9dadebc6ffb9e4bb882df8fa5e2b3be44f4cc: total 500 = allocated 500 + withheld 0 + residual 0
- entitlements: alice 450 kUSD, **bob 50 (40 wallet + 60 collateral), lending contract 0**
- pushPay [alice, bob, lending] 0x57884790d073f220a2020b4766112f9ce3d4b6d280dcc9c0c571f9884105ea48: Paid to alice and bob only; received alice 450, bob 50, **lending 0**
- states 1→2→3→4→5 (CLOSED): 0x924393fae9ac4eb2dfd127b30c1ab37ecb420040804a0cc0944807a232e7087b, 0x7bd469b5e9178f47bfcc4354c6e9dadebc6ffb9e4bb882df8fa5e2b3be44f4cc, 0x41ecead333f8eb1017e99225d2a776acfbe576316b2cb60867b19771c88c34a1, 0xc115e945294a8fc72df9cb7f97109489cca882a2a97ebfa1ab22e3c52185b8e8, 0xb6c1a3c467541a7bad524573831201385771daf2dcf30dd40c569bba16117428
**Gate: PASSED** — depositor receives the dividend, lending contract receives none.

## 2026-12-03 — Phase 4: KARRYR Mandates (real Aave v3 repay)
**Built:**
- `KarryrMandates` (Base): `setMandate(repayBps, reinvestBps, savingsBps, savingsTo)`, sum = 10,000; reinvest rejected until Phase 8 (`ReinvestNotAvailable`). `execute` (Payout only): each bucket = floor(amount x bps / 10,000); the rounding residual goes to the holder's wallet and is reported in `MandateExecuted`. Repay leg = router swap + `IPool.repay(usdc, amt, 2, holder)` in an external self-call wrapped in try/catch: any failure (no debt, router float short, Aave paused) rolls the leg back and sends that kUSD to the wallet (`MandateRepayFailed`). If Aave repays less than asked, leftover USDC goes to the holder.
- `KarryrUsdRouter`: DEMO, fixed 1:1 kUSD -> Aave test USDC, pre-funded from the Aave testnet faucet (brief: "only through a pre-funded router"). Clearly labelled; not a market.
- `KarryrPayout`: owner sets Mandates once; payment to a mandated holder is handed to Mandates (Paid still names the holder); per-action beneficiary list; `payAll(actionId)` (Control only).
- `KarryrControl.dividendPay(rvm, commandId, actionId)`.
- `KarryrRegister`: OPEN dividends with allocated > 0 go to `payPending`; at payTime + SAFETY_MARGIN a cron tick requests `dividendPay` on both chains (`PayRequested`, PAY_GAS 9M). Cron stays on until then. **Pay is now keeperless** (Phases 2-3 used a script pushPay).
**Deviation:** "rest to my wallet" is expressed as savingsTo = any address (the holder's own wallet allowed); the split's rounding residual always goes to the holder.
**Tests:** 61/61 (Probe 7, Phase1 16, Phase2 15, Phase3 10, Phase4 13). Matrix 9 (80/20 exact; non-round split, every unit accounted; odd amount, residual 1 to wallet); matrix 11 (two consecutive cycles repay twice, no user action); no-debt / router-short / Aave-paused fall back to the wallet without blocking other holders; debt smaller than repay returns leftover USDC; pay command on both chains, idempotent; mandate set after rt applies at pay time. payAll with 16 mandated holders: 2.61M gas with the mock pool (PAY_GAS 9M leaves room for real Aave cost). Phase 2 test updated: cron stays on after the cut until the pay command.
**Deploy v4** (`evidence/deploy-phase4.json`, `contracts/script/deploy-phase4.sh`): Register 0xff5C507350BC0c4996D4c57219BCEBdc4aeB22C1, Mandates 0xe075A9D741e0452dA07F143AB7AD17314FfBd3A7, Router 0x27b00F7Ce79ac571Ec89A30645fdc5C86D0C876D; router float mint 0xf3658175d636c9b2bffcde9a4f63e4a38af4372a6e2ec62bbb38c4f9432b0449.
**Live gate** (`evidence/phase4-mandate-1796253692.json`, `contracts/script/scenario/phase4-mandate.sh`): action 1, 0.5 kUSD/share, rt 1796253692, pt 1796253752.
- Test borrower = deployer. WBTC supply reverted `SupplyCapExceeded` (faucet WBTC 0xda31f4f756f33a5d84ab20cce78af11e0ced1339c9b22b987e56b26fc092267f, approve 0x6d2a1e04a3f61768dd0a6df5b74cc5681f768f5e7b1f527cca656c3981dc5cc3; unused). Collateral switched to Aave test USDT: faucet 2,000 USDT 0x03f3c18926882745abe806196acf449664dd8a64c99844a1ef6c487d6bf16d21; approve 0xe202b570b3dec1b48d7f4d7232435d92192a6bb3a84c3917c1333a68d554d5e3; supply 0x47b44c12b2f6e67637eb85fbfdd6588e43739d5f20d5fd11b199e762a1a109c3; borrow 1,000 USDC variable 0xc3aa498c1f757ee47a7e7c22e38debc530d30f0f9cc20b03d6c9f89fd107407d.
- setMandate 80/20 (savings = fresh address 0xC8DD46b1f27a34713A3257a19C617a17F1b65fC8) 0xe38bb9ff0f7d3a8a762823b325aac6266acd2f2f50041e46b3f59eda070c7e58; issue 1000 kAAPL 0xfdeafe4e279be1a838f25d27922776f426e0aacfa5c834df6ebb9ae53f08385f; 200 -> carol 0xfd8d5268d13286a3c8573c4aa1ef1ed3a7338c3fe190df73ab5f0113d8f3cfa1; declare 0x951412beba25571dc061189888c7dbb9d4541cc4cdaef074ee35cd8052b13c86.
- **No transaction from anyone after the declare.** Lasna PayRequested (both chains) 0x58008db87e04fc9918d2a4e76b2dc5d9f07d5bc958a332c582b016606d2a143d. Base pay tx 0xf54a558819da78cc76a5c8c3b2520537d4da904788c0edc39031a23d1f3fc901 (block 66659755, pt+67 s), sent by 0xf9f61c1d3325e2d4abb55dd9e0db84f7a0d914b0 (Reactive callback relayer, not our deployer).
- In that tx: Paid alice 400 kUSD, carol 100 kUSD; MandateExecuted alice amount 400, repaid 320, saved 80, residual 0; **Aave Repay(reserve USDC, user alice, repayer Mandates, amount 320,000,000)**.
- Aave variable debt (variableDebtBasSepUSDC.balanceOf) block 66659754: 1000000035 -> block 66659755: 680000036, fell by 319999999: the 320,000,000 repay net of 1 unit (0.000001 USDC) of interest accrued between the two blocks. getUserAccountData totalDebtBase 99983137500 -> 67988534720 (USD, 8 dp, at the oracle USDC price).
- Savings received 80 kUSD, Carol 100 kUSD. Register states 1->2->3->4->5 (CLOSED): 0xd546a4ec10d988c86111cb136464ec56407af3aa6a0a0e255ff0ccc7c40c3c3a, 0x81ac803f7202de312327e6f4b95389c774d9b033b36099c972491d90ce76c23a, 0xac542c7615f80ce6a6fcc0e2205c2dfaf6ede1c213ec0a7bb527f43484499e0f, 0xcd88028a3e1619d36409199855af6aa596d700a085c97a20906587fef95171a2, 0x8a4e821c82e4f52434e459244b6a50be3fe73ac6d85030b1978494b84bfd332f.
**Gate: PASSED** — the borrower's Aave debt fell by the mandated amount (Repay = 320 USDC exactly; balance delta 319.999999 because of same-interval interest accrual), with no user action at pay time.
**Script fixes during the run:** Base Sepolia RPC limits eth_getLogs to 200 blocks and its blocks are ~0.2 s, so the Paid-log search scans forward in 200-block chunks; `RESUME_DECL` collects evidence for a completed cycle without new transactions (used once; no second dividend was declared).

## 2026-12-03 — Phase 5: KarryrWatchdog
**Built:**
- `KarryrWatchdog` (second reactive contract, Lasna). Subscribes to the Register's MintRequested / FundRequested / PayRequested (Lasna) and both Controls' Ack. Cron10 subscribed only while commands are pending. A command not acked within ACK_TIMEOUT (90 s) is re-sent; at most 3 attempts including the original, then `Stuck(commandId)` and the action stays unopened. At most 8 commands examined per tick (round-robin cursor) and a per-tick budget (fund resend = 4, mint/pay = 1). Before resending it checks `Register.acked` (an Ack the watchdog missed still confirms the command). An Ack that arrives before the request event is remembered, so the command is never tracked.
- `KarryrRegister.resend(kind, ref, chainId, gasLimit)` (Watchdog only): rebuilds the payload from its own state (mint from the transfer record, fund from the record-time snapshot, pay from the action id) and re-requests it, so the callback still comes from the Register (the destinations only accept the Register as callback sender). Same commandId, so Control executes it at most once. Emits `Resent`. Register now has an owner (deployer) used only for `setWatchdog` (once).
**Deviation:** brief's gas steps 300k -> 450k -> 600k are applied as ratios 1 : 1.5 : 2 of each command's own base gas (mint 600k, fund 2M, pay 9M; capped at 10M, the largest limit accepted in the Phase 0 probe), because the fixed values are below what fund and pay need. Resending is done by the Register at the Watchdog's call, not by the Watchdog directly (callback-sender rule).
**Tests:** 70/70 (Probe 7, Phase1 16, Phase2 15, Phase3 10, Phase4 13, Phase5 9). Matrix 7 (Base fund starved with 50k gas -> no Ack; no resend before the timeout; resend at 1.5x opens the action; a late duplicate of the command produces no second Funded, earmark and entitlements unchanged); stepping 1.5x then 2x then Stuck, no 4th attempt, action stays FUNDING; mint and pay recovery; Ack missed by the watchdog confirmed from the Register; Ack-before-request; 8 per tick; only the watchdog may resend. Harness: MockSystem records each subscriber; logs are routed to every subscribed reactive contract. Watchdog fund-resend react estimate at 20 entries: 461k (< 700k).
**Deploy v5** (`evidence/deploy-phase5.json`, `contracts/script/deploy-phase5.sh`, `RESERVE_BASE=0`): Register 0x6D92071a415BCA42433b771D495724880e899815 (0x76f113795f53b039d9c8e977c4ecfaad2ca86f182418383ff5411d8edb475932), Watchdog 0xCE9fCCF3FADB08b0d5D83Cf3AF7c6a71DC52CC78 (0x139f2428e96ce677ec0dc64b6f962f8184eb4f92eb9c1ccd60e9d62359f6f3b4), setWatchdog 0xca293db913c7a37387d583773d00bda1794261bbc78b73727bf408b7111accc2, deposits 1 lREACT each (0x28560a51fdd87f6e0820946fac44a9e46528ec77bcef13302a3839020fcf12ed, 0x70559d864a478ba45f2b14222bbdd8257b67ac99242ab8bc1a6b6afa7674b721).
**Live gate** (`evidence/phase5-watchdog-1796294802.json`, `contracts/script/scenario/phase5-watchdog.sh`): action 1, rt 1796294802, pt 1796294862, Base fund command 0x2c71bebb2e357841dd8704c49d2dabe00b422e981a0417bbcfe49896fff8f9d9.
- issue 1000 -> alice 0x5419f891d957a2e29da175e3c20a85966950baf0eb703978f2372d818c9be35e; 200 -> carol 0xf07469b92d02fb2df7eca505873932dbd381ed7e0ec7db01025424aa1a6ed4a1; declare 0x80e69dd2013bff5fb4da087826fc561370c0141161a04f1db3030b80c0b12440.
- Cut on Lasna: fund requested to both chains 0x01671c67c3f7bcece6dfed0614793c7f5f447db4eeeadfdfa40b109e6ed0078c. **Attempt 1 failed on Base for real** (Payout reserve 0 -> `InsufficientReserve` -> Control reverts, `executed` stayed false, no Ack). Unichain acked.
- The Lasna public RPC dropped a connection mid-script (tcp timeout); the run was resumed with `RESUME_DECL` (no transactions in resume mode). Reserve top-up (the fix) 0xbcb53535f24dda5a9fe0c41eb1105d5f50d5bfcb94c019171fbca2e6ed734ca5 at Base time 1796294990.
- Watchdog attempt 2: Resend tx 0x16097b520409bf4e86a1dc84c772dd19e562af6424c0b3f68a6b9ab15bbfd092 gas 3000000 (1.5 x 2M) — sent before the top-up landed, failed again (no Ack).
- Watchdog attempt 3: Resend tx 0x28d09407ac50dfacd9e756507662cfcfc04c0789019970dd4f37651f0a9a81a7 gas 4000000 (2 x 2M) — **Base Funded once**: 0x1107a7c74d00e1212f0250658ecba490ae3f281b4713d37c2abb830a4d328a1f (same tx carries the Ack). Watchdog Confirmed(attempts 3). Stuck: none.
- **No double funding:** exactly 1 Funded log on Base since the declare; Control.executed = true; entitlements alice 400, carol 100 kUSD.
- Dividend then OPEN -> paid by the Register's pay-time command (Base Ack 0x53ee0f56300b05520022e4d210c9e139c6ab84493ec2e24724f0b2f14e16e747) -> CLOSED; carol received 100 kUSD; earmarked back to 0.
**Gate: PASSED** — a callback dropped on purpose was recovered by the watchdog with gas stepping; funded once.

## 2026-12-03 — Funding top-up
- Maris funded the deployer with 0.07 Sepolia ETH. Faucet request 0.06 Sepolia ETH -> 6 lREACT: tx 0x42cb5f824f992c7fc840556d60c5c858709eea8f96ef307f007fed17b7c6b2d5. Lasna deployer now 6.84 lREACT.

## 2026-12-03 — Phase 6: KARRYR Sync (splits) + ex-dividend
**Built:**
- `KarryrRegister` split state machine: Declared -> Preparing (pause sent PREPARE_LEAD = 30 s before the effective time) -> Prepared (both Acks) -> Committing (at the effective time: multiplier x num/den + rescale every target) -> Resuming (sent **only after both commit Acks**) -> Done. Abort (`KarryrIssuer.abortSplit`) honoured only before commit: Declared -> Aborted; Preparing/Prepared -> resume without commit -> Aborted; after commit it is refused (`SplitAbortRefused`, forward-only). One corporate action at a time: a dividend declared during a split is rejected (reason 3), a split declared while a dividend is armed or funding is rejected. Register keeps the cumulative committed multiplier; dividends are declared per display share and converted to per raw unit. Ex-dividend: at the first tick at/after the record time (the cut has priority) the Register sends `exDividend` to Base; never for a failed dividend. 19 subscriptions (issuer: dividend, split, abort). Register 23.4 KB (< 24 KB).
- `KarryrControl`: `splitPrepare / splitCommit / splitResume / exDividend`, strict per-action step order (a step out of order reverts, no Ack; after resume a late prepare/commit can never re-pause or re-scale). Split targets set once: Base [lending, pool, orders, alerts], Unichain [lending].
- `KarryrLending`: pause hooks (deposit/withdraw/borrow/liquidate paused; repay never) and `applySplit` (price x den/num: collateral value unchanged).
- Base demo contracts: `KarryrPool` (constant product, caches display reserves -> `applySplit` rescales; `exDividendAdjust` lowers the cash reserve by amountPerShare x shares, owed to the LP), `KarryrOrders` (escrowed limit sells, rescaled amount and price), `KarryrAlerts` (thresholds rescaled), and `NaiveLending` — a CONTROL market (records ERC-20 amount at deposit, prices from the pool), not part of KARRYR.
- `KarryrWatchdog`: also tracks `SplitRequested` (ref = actionId << 8 | step) and `ExDividendRequested`; Register.resend rebuilds the current step's command; base gas from `Register.baseGas(kind)`.
**Tests:** 81/81 (Probe 7, Phase1 16, Phase2 15, Phase3 10, Phase4 13, Phase5 9, Phase6 11). Matrix 10 (Unichain commit starved: Base committed but stays paused, no resume requested until the watchdog's resend is acked); 10-for-1 end to end (naive liquidatable, KARRYR not; pool $10; order 100 @ $12; alert $9); paused between prepare and resume with repay open; abort while declared / before commit / refused after commit; Control step order; dividend rejected during a split and split rejected while armed; dividend after split per display share; ex-dividend price drop and the pool paid as a holder. Split react paths: prepare tick ~211k, step-ack ~78k. Test harness refactor: `WatchHarness` (watchdog + failure injection) shared by Phase 5 and 6.
**Finding (test):** forgetting to relay the pool-liquidity transfer to the Register made the Payout reject the fund (`HolderMismatch`) — the destination re-verification caught a stale mirror, as designed.
**Deploy v6** (`evidence/deploy-phase6.json`, `contracts/script/deploy-phase6.sh`): Register 0xDCA8ACcA65138Fdf245b7b516bd52Aa67B2bF9b3 (0x497d20ae61e0bf258b2f8f6e1fc782ee926560a6913ea75b21d22728abcd3aeb), Watchdog 0xf72112C5A6DE7Ed3ab77159e23f8eA7A7B560316; deposits 2 / 1.5 lREACT.
**Live gate** (`evidence/phase6-split-1796296970.json`, `contracts/script/scenario/phase6-split.sh`): split 1, 10-for-1, effective 1796296970. Chidi = fresh wallet 0x70d40640E608f23776A1D5e2258F450ba0C6AD75 (key in memory only).
- Setup: pool liquidity 0x33054a68ef624d9bbd811e1342dfd1609ad40eb928948d4f5651e493ff8db4fb (1000 kAAPL + 100,000 kUSD -> $100); order sell 10 @ $120 0x395583544cff7ae234e50d8e55e8f3d8f851d413bd61416a38b1f6504d5b878b; alert <= $90 0x83fd6a852a724c5d37b360b9c6b3e3ef044de4a28e93fe4250da4f8142ce445a; chidi 200 kAAPL 0x7955f73f2f488aa64e71f1672a78a70022fa42aaeca9e78677f8920b03decafa; deposit 100 KarryrLending 0xd78078b0cb97a519971510a25c1ae304e2a841301c68c1cd5932e45ab5850528; deposit 100 NaiveLending 0xb006af7b4bed4c361d49f138a2680c0b9c2f444ac91917cd34c71742c4a18a33; borrow 4,000 from each 0x8022c3b1bbbe78ca1fe109781af71fe4f5b074e1ee7207d96013437196175395 / 0x31b048456079f9d69752e0cb897c2e71fab75c24f71221ce549cbffd83e87f5a.
- Declare: 0xf39aecdb65a16fe56920f678a5273e90362ffdd22ffd682c05ea7178a9c0e236. No further transactions until done. Observed: Lasna state 1 -> 3 (both chains paused) -> 6 (both unpaused).
- Commands and Acks:
  - prepare: requested 0x911dc6d3ee7f250fbca45c73b968b88a05c51d9ee3c168859f4999f492b19993; Base Ack 0x9d678399b648415cbfe27670069211d67b89bb7dc2113f7d2daf3d743971e06a (t=1796296941); Unichain Ack 0x858d513bf58cc8d3acb774d2a9f8224154d795019f97be07e887dbc59cb0c66d (t=1796296943)
  - commit: requested 0x98aba84a406e37af0e36ea21541276ca89e427d0d14a0ad10f6779f93a8e04f1; Base Ack 0x94db4268c6e2597ef53230208237ed3da77e56afb17016f49d3cc790f9f7e194 (t=1796296973); Unichain Ack 0xe3c5945c213adbe43cbbca158e3505dfd703c90626fb813c3d71ecc39e5fc317 (t=1796296974)
  - resume: requested 0x0d06ab538098b296101995f9cf86d221aada07cfe46f1921b834ab0f27d9b4f3; Base Ack 0x3d0cf2130c592b8cec80a5a683c69ed52166799f60edfd2a223468072ce209a0 (t=1796296975); Unichain Ack 0x08abfae6f7c1430c63138e12025c580316f52b99712b1304fbceed6eb5b12e2d (t=1796296976)
- **Every chain acked the commit (latest t=1796296974) before any chain resumed (earliest resume Ack t=1796296975); the resume was requested by the Register only in the reaction to the second commit Ack.**
- Before -> after: multiplier 1 -> 10 on Base and Unichain; pool price $100 -> $10; KarryrLending price $100 -> $10; Chidi collateral value KARRYR $10,000 -> $10,000, naive $10,000 -> $1,000; order 10 @ $120 -> 100 @ $12; alert $90 -> $9.
- **Naive control market liquidated Chidi: 0xee832dab005a792060c58c5001316ac38db034f7fac55ff167f7bf76774dd40b. KarryrLending.liquidate(chidi) reverted `Healthy()` (selector 0xda1dae0c, eth_call from the deployer).** The scenario's first run matched the wrong selector and wrote `karryrLiquidationRevertedHealthy: 0`; the raw revert data (0xda1dae0c = `Healthy()`, `cast sig`) was recorded in the same file, the flag was corrected to 1 and the script fixed.
**Gate: PASSED** — live 10-for-1 split: the naive control market liquidates the test user, KARRYR's does not; every chain acked before resume.
**Not shown live in this phase:** the ex-dividend pool adjustment (tested in Foundry only).

## 2026-12-03 — Phase 7: KARRYR Rights adapters + Claims
**Built:**
- `CustodyLedger` (shared): per-beneficiary held raw amount with timestamped checkpoints (`custodyRawAt`, re-verified by the Payout) and `Custody(beneficiary, amountRaw, kind, time)` carrying the ABSOLUTE amount.
- `KarryrVesting` (grants with cliff + linear vesting; every share held for a grantee — unvested or vested-unreleased — pays the grantee), `KarryrClaimLink` (escrowed gift behind keccak256(code); commit-reveal claim in a later block so the code cannot be front-run; dividends held for the gift and handed to the claimer, or forwarded if paid after the claim; sender may cancel), `KarryrVault` (vkAAPL shares minted 1:1 against raw kAAPL; every share movement re-attributes custody, so the dividend is pro rata to shareholders; direct donations are unattributed -> withheld).
- `KarryrPayout`: held beneficiaries — a custodian registers keyless addresses derived from (custodian, key) (`registerHeld`); payments to them go to that custodian (`onHeldPaid`). A real address can never be redirected. `claimOf(actionId, beneficiary)` returns the KARRYR Claims record (chainId, amount, paid); entitlements have no transfer path.
- `KarryrRegister`: `Custody` events set the attribution (absolute) through the existing snapshot-on-write custody path; `addCustodian(chainId, adapter)` (owner only, once per adapter) marks it a custodian and subscribes to its Custody events.
- **Register size:** adding this reached 24,477 B (99 B under the 24,576 B limit). A per-file optimizer profile did not reduce it, so unused public getters were made internal (snapshot maps, seenLog, cmdAction, isHolder, payPending array, internal constants, supplyAt/totalAt/custodyAt): now 23,340 B. No behaviour change; all tests pass.
**Tests:** 91/91 (Probe 7, Phase1 16, Phase2 15, Phase3 10, Phase4 13, Phase5 9, Phase6 11, Phase7 10): vesting (unvested -> grantee; partly released before rt counted once), claim link (held until claimed, same-block claim and code-without-commit rejected; claimed-before-pay forwarded at pay), held address cannot be hijacked, vault pro rata after a vault-share transfer, vault donation withheld, selling stock and vault shares after the record date keeps the claim, all custody types (incl. lending) in one dividend, addCustodian owner-only once.
**Deploy v7** (`evidence/deploy-phase7.json`, `contracts/script/deploy-phase7.sh`): Register 0x37DeA27621f845f4e88807466CB66ad0B881B1bF (0x04f802bc0cc1467efa73cec878fbd59cc0badb01f5db49e680e7bce8d97dd9e6), Watchdog 0x647b648e5c05fD4cA1E5BA3BD27248B553d6f462; deposits 1 / 0.5 lREACT (deployer has 0.25 lREACT left on Lasna).
**Live gate** (`evidence/phase7-rights-1796298460.json`, `contracts/script/scenario/phase7-rights.sh`): action 1, 0.5 kUSD/share, rt 1796298460. Fresh wallets (keys in memory only).
- Vesting: grant 80 kAAPL -> Dami (cliff 30 d, 1 y) 0xa865e627b75c87c6480b21904e8db21d5d7ea217bd47056a0223669837a0af57. **Dami entitled 40 kUSD and received 40; vesting contract 0.**
- Claim link: gift 40 kAAPL 0xfa27f39e473b009a158032531ab437a498335229c59f06407cb1e4ed094b71d8 (held beneficiary 0xe761e4c674543Eaec4bf3976c9Ec47Bec4B77495). Entitlement 20 kUSD; after the pay-time command 20 kUSD held in the link. Ezra committed 0x18af66c4e5cc62b536af4d29cc74cf6175f0e36727eedb724633baa720aa65c4 and claimed 0x991acf017bccc5b3a5bdd80e2590308f729fd08109a8683a36b124d0e71a6484 in a later block: **received 40 kAAPL and 20 kUSD**; link left with 0.
- Vault: Fay deposits 60 0xb604776e0feb45a1ee5469db7800fa3168402cd74b9b9d4feeeb27c014386776, gives 20 vault shares to Gus 0xe68d366f82388919ccd06d1e155252a8e54d59056c12aad6e555bf8d45cb72b0. **Fay 20 / Gus 10 kUSD (pro rata 40 / 20); vault contract 0.**
- Claims: Hana held 50 and sold all to a buyer at rt+8 s 0xa58483d03c4d6bfb70d0e52b5c0e3225a0c9c4527dc106c577abb86e37bdea14. **Hana claimOf = (84532, 25 kUSD, paid) and received 25; buyer claimOf = (84532, 0, not paid), received 0.**
- Paid by the Register's pay-time command (no pushPay). States 1->2->3->4->5 (CLOSED): 0xcafab32fbfc38f549b1c13e1e6519b9d1cabbc3b9cfb744602bb3e18a5b4edab, 0xc54e7902ffd4c1cbac9155fa7f43aad4d552be82981ec2edbf8374816a7c4b20, 0x5daaf07d59a1571fa03bfe6f5c67a29655ad90dcfec8728d5119255908196c8d, 0x221583950ce4e96bfb7e81f3704769a522921a1994cfb1eccffba5fd967bca5f, 0x19c458893da21fdecffda1339e20dcbda621c5139ba478d67ba141dc7f226ca3. DividendBalance total 115 = allocated 115 + withheld 0 + residual 0.
**Gate: PASSED** — each custody type pays the right beneficiary; selling after the record date keeps the claim.

## 2026-12-03 — Funding top-up
- Maris funded the deployer with 0.032 Sepolia ETH. Faucet request 0.035 Sepolia ETH -> 3.5 lREACT: tx 0xea379616201aed125964cd7923dbca7f0bea48af17f317acc6d225564d533a7f. Lasna deployer 3.93 lREACT.

## 2026-12-03 — Phase 8: mandate options (reinvest + savings)
**Built:** `KarryrMandates` reinvest leg: buys kAAPL from the demo `KarryrPool` with reinvestBps of the dividend and sends the shares to the holder (self-call `reinvestLeg`, try/catch: pool paused during a split or unusable -> that kUSD goes to the wallet, `MandateReinvestFailed`). Savings (Phase 4) unchanged. Buckets are floor(amount x bps / 10,000); rounding residual to the holder. Swap takes the pool price with no minimum (DEMO pool, single LP) — documented in the contract. Constructor now takes the pool; `ReinvestNotAvailable` removed.
**Tests:** 96/96 (Phase 4 suite 18 incl. 5 new): reinvest + savings in one cycle (exact shares from the constant-product formula, nothing left in Mandates), repay + reinvest + savings exact, reinvested shares count at the next record date, empty pool reverts the leg, paused pool falls back to the wallet with savings still paid. Gas test adjusted: the pool and the LP are holders, so 14 mandated users keep the chain at the 16-holder cap (payAll 2.39M with the mock pool).
**Deploy v8** (`evidence/deploy-phase8.json`, `contracts/script/deploy-phase8.sh`): Register 0x046c74B3fcfD2734dca9ac0c87bc1f50090A259B, Mandates 0xFd0b23752f5Aa4EDB74CF6a7C950Da5B645BFfec, Pool 0x1209AAB963C4385c0428b7173e71AAAb845bE2c7.
**Live gate** (`evidence/phase8-options-1796300683.json`, `contracts/script/scenario/phase8-options.sh`): action 1, 0.5 kUSD/share, rt 1796300683. Ivy = fresh wallet 0x907B01eD9AdCB4a413872312eAB85196E69EE81B (key in memory only), savings = fresh address 0xfB2EfbFAd9f24ea0D55D45C41AF815955f5a65BC.
- Pool liquidity 0xd0a8dfe92cfc5bc889cc4269f8e1a1896fd5cd7c5fdabf7c1e55d46aab3b9a43 (1000 kAAPL + 100,000 kUSD -> $100); issue 100 -> Ivy 0x53351578be7220de1a13b385cd9ebfc8d0724a32ac555c683be567d5498b2092; Ivy setMandate(0, 6000, 4000, savings) 0x50d7eeec32d988339b91dcf7290155d4dc1b823e5e76f3eebe57f4093e259560; declare 0x2230e710c79d28733534237e672abd7d475ee756d38022da6584bee8f3de87bc. **No further transactions from anyone.**
- Pay tx 0xce64304e41c3ba8916dab9bad6ac269bbe08881df083fe9ae2e44551232b526d sent by 0xf9f61c1d3325e2d4abb55dd9e0db84f7a0d914b0 (Reactive callback relayer): MandateExecuted amount 50, repaid 0, **reinvested 30, saved 20**, residual 0; Reinvested cashIn 30 kUSD -> sharesOut 0.301417 kAAPL (pool Swap event in the same tx).
- Ivy kAAPL 100 -> 100.301417; savings received 20 kUSD; Ivy kUSD 0. Dividend CLOSED.
- **Ex-dividend shown live (was test-only in Phase 6):** KarryrPool `ExDividend` tx 0xc9fcff378d06a39b4eb2e159d12e1ef93a0df414aeaf309725ba335f7c0be6d9: amountPerShare 0.5 kUSD, cash removed 500 kUSD, price $100.00 -> $99.50; Ivy's reinvest buy then moved it to $99.56.
**Gate: PASSED** — reinvest and savings both executed in one dividend cycle, with no user action at pay time.

## 2026-12-03/04 — Phase 9 (P2): fixed-rate lock + issuer report
Maris said "Do Phase 9 (P2)". P2 items: (1) fixed-rate lock, (2) issuer report, (3) cross-chain netting. (1) and (2) built and run; (3) not built (see end).
**Built (1):**
- `KarryrRateSwap` (Base): interest-rate swap on Aave v3 USDC variable debt. Two ERC-721 positions per swap (2*id fixed payer, 2*id+1 floating payer), kUSD margin per side. `open` (fixed payer) / `accept` (floating payer; start index read on-chain from Aave `getReserveNormalizedVariableDebt`). `settle(rvm, id, k, indexEnd, floating, fixed)` callback-only from the agent: re-checks the fixed leg from its own terms and the floating leg from the index, nets them, pays the winner's position owner from the loser's margin (capped at that margin). Margin call when a loser falls below maintenance; if still below at the next settlement the swap is UNWOUND (margins returned). Matures after `periods`. `topUp` clears a call.
- `PositionNFT`: minimal in-repo ERC-721 (OpenZeppelin IERC721 + receiver check). **Deviation:** the installed OpenZeppelin 5.7.0 ERC721 implementation requires solc ^0.8.31; this project is pinned to 0.8.29, so the implementation is ours, the interfaces are OpenZeppelin's.
- `KarryrRateAgent` (Lasna): subscribes to Aave `ReserveDataUpdated` (USDC only, topic1 filter) and the swap's SwapStarted / Settled / SwapClosed. Keeps the last 8 index observations; at each period end computes the index at that time (last observation compounded at its rate) and requests `settle`; resends unconfirmed settlements with the same index after 90 s at 1x / 1.5x / 2x gas, max 3. Cron10 only while a swap is live. At most 4 settlements per tick (8 measured 910k gas > 700k; 4 measured 486k).
- **Aave math check (live):** compounding 1 + x + x^2/2 + x^3/6 with x = rate*dt/year and half-up rayMul reproduces Aave's `getReserveNormalizedVariableDebt` from the stored index/rate/lastUpdateTimestamp to within 1 ray-wei (checked at 12 Base blocks). The older 3-term binomial formula was off by ~1e-19 and was replaced. The exact rounding of this Aave version is UNVERIFIED (±1 ray-wei).
- **Known approximation:** a Reactive LogRecord has no block timestamp, so an observation is dated when the agent receives it.
**Tests:** 104/104 (Phase 9: 8): compounding vector; 3 periods to maturity with the fixed position sold mid-life (settlements follow the NFT); margin call then unwind; margin call met by top-up; settle rejects wrong fixed/floating legs, wrong period, early settlement, wrong sender; agent resends the same index with stepped gas and stops after 3; other reserves ignored; tick gas.
**Live run** (`evidence/phase9-rateswap-1796335377.json`, script `contracts/script/scenario/phase9-rateswap.sh`). Fixed payer = deployer, floating payer = Kofi (fresh wallet 0x9C325D7791Aed5aBD079baC7c204b26c41f9e951, key in memory only). Notional 1,000,000 kUSD, period 120 s. Aave USDC variable rate at the time ≈ 0.535 %/yr (I first misread the ray scale as 5.35 %; corrected here), so the fixed payer paid in both swaps.
- Deploy: RateSwap 0xc4a2aba05e4fafa6423dac6cf59b192dcb38331234eff7d24bc4ae06c8e330a1, agent 0xfbfc37c8bc6560837538c9edae5e9336edf5dc5d73a86d198dba5ab2385ade1a, deposit 0.5 lREACT 0xc7d9cb766b24c952dd995005d98e9fb42de468f4124281c2d426cb3e91cf8e8e.
- Swap A (fixed 4 %, 3 periods, margins 50/50 kUSD): open 0xd6fd1c66ceea9cd7ce96a0f8ef9a58610e4b4d35686c1f39c5d7518427246696, accept 0x62c2e26c5aefedbfa12c4e586500a500aebf22f0f4ffc7200c08d271a11c4d8a. Settled k=1 0x2f1cfd545efdc936b3aa6449ab9d94a05680f86c4f117ea5f36e8d49fe6419c0, k=2 0x6d01eba8524cd07ae082e0e032b9276d49a86e54fcade211671e79c6418f02ae, k=3 0x8b3af557e09065ad43505e23c6dcd3b15783911e71d383bbb6bd398fc49423db: each floating 0.020353 kUSD, fixed 0.152207 kUSD, net 0.131854 kUSD paid by the fixed payer to the floating position owner. Closed at maturity (status 3) in the k=3 tx.
- Swap B (fixed 50 %, fixed-side margin 0.35, maintenance 0.25): open 0x49d1cf91dd6b26aaa7a79112bc0933c721b33aa8cedc7ac193c7cea39d1a181c, accept 0xb60f1e7af127bdbe808067ac4a16bcac2a4c9bcaaaafac498c1755b9b715dd98. k=1 0x08430c36fd0d5712e17a2480c370677e936c5dca30171c447204e4299476f951: net owed 1.882234 kUSD, **paid 0.35 (the whole margin; the shortfall is not covered — margin is the only collateral)**, MarginCall(side fixed, margin 0, maintenance 0.25) in the same tx. No top-up -> **unwound** (status 4) at k=2: 0x2e1d4b5ebb92a48fe089e6948191a4ba9a64c0e5f55108f89e501642de8b7aff.
- **Agent index vs Aave on-chain** (Base block at each period end, `getReserveNormalizedVariableDebt`): swap 0 k=1: diff 0 ray-wei (rel 0.0e+00); swap 1 k=1: diff -1 ray-wei (rel -7.7e-28); swap 0 k=2: diff -351578304240 ray-wei (rel -2.7e-16); swap 1 k=2: diff -511386625219 ray-wei (rel -3.9e-16); swap 0 k=3: diff -3298156839718 ray-wei (rel -2.5e-15). k=1 exact/1 wei; later settlements 3e-16 to 2.5e-15 relative (they were computed after the agent outage below, from older observations).
- **Incident — agent ran out of lREACT:** after period 1 the agent's 0.5 lREACT deposit was used up (debt 0.0005726 lREACT); Reactive stopped delivering cron ticks and Aave events to it, so periods 2–3 were not settled on time. Top-up 0.4 lREACT via depositTo 0x9e59f69ef7e8b5089cf83e45179e911bdf2c738e15761275c1d118f79db5d142 paid the debt; the agent resumed by itself and settled the overdue periods (A k=2, k=3; B unwound). Lesson: an always-on Cron10 subscriber with frequent Aave events burns lREACT quickly — budget deposits by expected reactions, monitor `SYSTEM.debt`.
- Script incidents (no on-chain effect): wrong working directory (nothing sent); status parser misread cast's `[1e12]` annotations and wrote an empty evidence file too early (deleted); Base public RPC connection drops; `cast find-block` fails on a pruned RPC (replaced by a binary search from the swaps' first block). Evidence was collected with `RESUME=1` (no transactions).
**Built (2) issuer report:** `contracts/script/report/issuer_report.py <deploy-json> <actionId>` — reads only from chain; writes a cross-chain cap table at the record date (per chain: beneficiary, raw in wallet at rt, raw via custody, display shares, kind, plus record-time supply) and a paid-versus-owed CSV, and checks owed == Register allocated. Run on the Phase 7 dividend: `evidence/issuer-report-phase7-a1-captable.csv` / `-payments.csv` — 5 beneficiaries, cap table sums to the record-time supply 230 kAAPL, owed 115 = paid 115 = Register allocated 115, outstanding 0, reconciles: true. Needs a v4+ deployment (Payout.beneficiaries / claimOf); the v2 cross-chain dividend cannot be reported.
**Not built (3) cross-chain netting:** each chain's Payout is pre-funded locally, so no dividend cash moves between chains today and there is nothing to net. Building it needs a cross-chain kUSD transfer path first. Recorded in IDEAS.md; not started without Maris's go-ahead.

## 2026-12-04 — P2 (3): cross-chain netting of dividend cash
Maris: "Build netting first".
**Built:**
- `KarryrCashNet` (each chain, callback receiver of the agent): `request(to, amount)` escrows kUSD for a recipient on the other chain; `settle(rvm, batchId, outIds, tos, amounts)` settles this chain's outgoing requests (their escrow becomes float) and pays the incoming recipients from the chain's balance. Idempotent per batch; reverts (no BatchSettled) if the float cannot cover the incoming amount.
- `KarryrNetAgent` (Lasna): follows CashRequested on both chains; when the oldest pending request is 60 s old it closes a batch (≤ 10 per direction) and sends each chain one settle. Gross A->B = X, B->A = Y: only |X - Y| draws on a float. Resends an unconfirmed side only (same batch, 1x/1.5x/2x gas, max 3). Cron10 only while requests are pending or a batch is open. Requests are append-only lists and a batch is an index range: an earlier version copied arrays and measured 1.93M gas per full batch; the range version measures 455k (< 700k).
- **Deviation:** kUSD (v8) is mintable only by its deployer and has no burn, so cash does not literally cross chains. CashNet is lock-and-release against a pre-funded float per chain (as liquidity bridges work); netting means only the net amount draws on the receiving chain's float.
**Tests:** 112/112 overall (Phase9Net: 8): net 150 vs 100 -> floats +50 / -50 with both recipients paid in full; one direction; reverse direction wins; float short -> that side unconfirmed, re-sent alone after a top-up at 1.5x gas; lost callback re-sent, no double pay, late duplicate a no-op; 12 requests -> batches of 10 + 2; only the agent via the proxy may settle; batch-close gas.
**Live run** (`evidence\phase9-netting-1796335890.json`, script `contracts/script/scenario/phase9-netting.sh`): deploy CashNet Base 0x66870fb7331a0849ae41fa59d3a749391e7c8b4236b6a45d6adde4c970e15aea, Unichain 0x446f863b371ad03e7c219760edeef75f82156a47e4c47181b7505c2fd94ac9a0, agent 0x8da855293c552925482fecdef29aa5f44e94152f8d16be9278eccb30a258f452 (deposit 0.3 lREACT 0xf6b227e5c0445642c95b9040ab1f6a2f1a63b8563622498341490088912fcc25); floats 1,000 kUSD each.
- Requests within one window: Base -> Unichain 150 kUSD to a fresh holder 0xc390d487796B393B2aE68952Fd9900B4156Ed968 (0xb1857da78db67aabac412250f6dc232cb3a0ced814a0192784b3f28d99e0ef7e); Unichain -> Base 100 kUSD to the issuer (0xe5e323362168879535cb983796dededaea0d4dd127b90b1e90f2ac1a2f64b0d7).
- Agent batch 1 (0x33d45bd874b82172b62af121790eda76af74e83f82840b9da6548e0797a962ff): gross Base->Unichain 150, Unichain->Base 100, **net 50 from Base**.
- Base settle 0x6ff9619cd26ea7f5b8e11b6771dcaf51b7e287b639b3209df8b7bff3f3c87b13: outgoing 150 settled, paid the issuer 100, float +50. Unichain settle 0x1102930a2263180e40b444e4fec3187944985b91336929db2569d7305cae1bd5: outgoing 100 settled, paid the holder 150, float -50.
- Floats: Base 1,000 -> 1050; Unichain 1,000 -> 950. Holder received 150 kUSD on Unichain; issuer on Base -150 +100 = -50 (1149.254438 -> 1099.254438).
**Result:** 250 kUSD of gross transfers settled with 50 kUSD of cross-chain liquidity: only the difference moved. All three P2 items are now built and run live.

## 2026-12-04 — Description match + the five-person demo (v10)
Maris: "build it to match the description, build what is left".
**Built (tests: 118/118 across 11 suites, Phase10 6 new):**
- Register: Cron100 (~2 min, topic verified on Lasna in Phase 0) while waiting, Cron10 within 240 s of the cut / ex-date / pay / split step or while a bridge mint is queued, off when idle (`cronMode`). Ex-date command to **both** chains. Every command emits `CommandIssued(commandId, chainId, epoch, seq)` (epoch = action, seq per chain); duplicates still dedupe on commandId. Register trimmed to 23.8 KB (unused views internalized / removed).
- `KarryrOptions` (DEMO covered calls), rescaled on split (amount x num/den, strike x den/num), paused between prepare and resume; on both chains.
- Mandates on other income: `KarryrMandates.setIncomeSource`; `KarryrRateSwap.setMandates` routes a position owner's net settlement through their mandate (rate lock linked to mandates).
- v10 deploy: KarryrPool / Orders / Alerts / Options on Unichain too; both Controls get 5 split targets and their own ex-date pool.
- Frontend: holder wallet actions (approve, deposit collateral, borrow, set/clear mandate); issuer "download paid-versus-owed CSV" (`/api/report`, checked against v8: owed 550 = paid 550 = Register allocated 550).
- `contracts/script/scenario/demo-five.sh`: the five-person demo on one record date.
**Findings during the live demo:**
- **Reactive fees:** an active Register burns lREACT fast (each reaction costs; Cron10 ticks every 10 s). v10's first Register (4 lREACT) and Watchdog ran dry within hours; Reactive then stops delivering (dividend 4 sat at OPEN ~7 h) until `depositTo` pays the debt (top-ups 0xa0f62441…4b6e Watchdog 1.5, 0xdebae8bf…f2e5 Register 3). Lesson recorded in IDEAS (monitor debt; budget per reaction).
- **Unichain delivery lag:** one fund callback to Unichain took ~15–20 min to arrive (Ack came late; the Watchdog did not need to resend). Demo waits raised to 40 min.
- **Capacity limit (by design):** dividend 5 on the first v10 deployment (`deploy-phase10-a.json`) was refused at the cut — the supply invariant held, but Base had more than MAX_ENTRIES_PER_CHAIN = 20 beneficiaries after four interrupted demo attempts — state FAILED, no command sent, no money moved. A deployment therefore holds one five-person demo; each run below used a fresh deployment.
- Script failures (no on-chain effect): RPC drops (retry wrapper added), SIGPIPE from `| head`, short waits.
**The demo — two clean runs in a row, each on a fresh deployment, no manual fixes:**
- `deploy-phase10-b.json` Register 0x9683F7a2671aa27a8391B799183B0D5B3aB92221; dividend 1, record 1796371710:
  - Alice bridged at rt-5 s (0x4879bee04a3765f4b007693adcc50f30aa6bb733a4ebaf0dc0f04363b5e81d6f): naive snapshot raw on both chains at rt = 0 + 0 -> pays 0; KARRYR paid 50 kUSD on Unichain (0x18b9fa5f429b49a2dc3f68ca5a3f993f248650b5ef07ff1a1bf8c4f982490086).
  - Bob: entitlement 50 kUSD, lending contract 0; Aave Repay in the pay tx 50 USDC; variable debt 100.000001 -> 50.000007 (0xe312948783a510913adbddfa02472c9795a9bad6144735a2980eef36f5c082bd).
  - Dami 40 kUSD (vesting contract 0); Ezra's gift held 20 -> delivered on claim 20 (0x102614683028aa6d3463f4d80484a17eb16e5102a7ac02f4f7eda220a74dc0bb).
  - Chidi, split 2 10-for-1 (0x5f882a2875da03fa68a241a151fa13cf57c37e4810df97549702fa4a0c68e447): KARRYR collateral value 10000 -> 10000, liquidate reverts 0xda1dae0c (Healthy()); naive 9950 -> 995, liquidated (0xb2c27531b57cb83c63d44819e062b32f72e25fa0cfe43f289325a97685f19ba8).
  - Ex-date on both chains: 0xf1bcfba616cb072e024d8f71c2173c06d791ca26448db500756f36095af86e77 price -> 99.5, 0x815bbc93b3e3d7dc2c00810d4a246e8dc4aa54ca7af47e38e471276772eaddec price -> 99.5.
  - Ledger: 10 Invariant events, all hold: True; DividendBalance total 1160 = allocated 1160 + withheld 0 + residual 0; dividend states [1, 2, 3, 4, 5], split states [1, 2, 3, 4, 5, 6].
- `deploy-phase10-c.json` Register 0xCC1bF560103AF20f8bAAdc35945Ac44f02868947; dividend 1, record 1796372629:
  - Alice bridged at rt-8 s (0x2604f1079d2d785d7ad36519a7ba0cbdc15f832b1c1c120d1d086282b72312ce): naive snapshot raw on both chains at rt = 0 + 0 -> pays 0; KARRYR paid 50 kUSD on Unichain (0xc21cdb8c4099657dd5acd77117ba81a4f000841a97f6e2559f3d3765aaa9226c).
  - Bob: entitlement 50 kUSD, lending contract 0; Aave Repay in the pay tx 50 USDC; variable debt 100.000001 -> 50.000007 (0x87d2f20395764176df618a6da4bfbc3afcacac7740bddeabf0cc84251741198f).
  - Dami 40 kUSD (vesting contract 0); Ezra's gift held 20 -> delivered on claim 20 (0xd3eb522dec85532a727e01b0b3db5387abedfe3901b07ec2c2daafe70b742406).
  - Chidi, split 2 10-for-1 (0xf7533acdbd0d19377e4316140ee797f5399060dfc5e0d0536a702eafe50b7f21): KARRYR collateral value 10000 -> 10000, liquidate reverts 0xda1dae0c (Healthy()); naive 9950 -> 995, liquidated (0xad7cce9e001c8c65a3f63f3809574ceea6d16b701e7ced6bdd35f228b623b0da).
  - Ex-date on both chains: 0xdfab965494298a5cb61a294c847334c9f4f516861be976ef18636a98fd66eb41 price -> 99.5, 0x056c2f9ce998db43cf90093fdc2e11e075b8315971dabcf080c052a9ee55c9a2 price -> 99.5.
  - Ledger: 10 Invariant events, all hold: True; DividendBalance total 1160 = allocated 1160 + withheld 0 + residual 0; dividend states [1, 2, 3, 4, 5], split states [1, 2, 3, 4, 5, 6].
**Definition of done item 4: PASSED** (five-person demo end to end, twice in a row, from the scenario script). Item 5: zero unexplained invariant discrepancies in both runs.
Funding: faucet 0.15 Sepolia ETH -> 15 lREACT (0xd4f8e3a0…3ded), 0.1 -> 10 lREACT (0x1f28d9e9…a986).

**Latency (current deployment `deploy-phase10-c.json`):** 25 complete transfers across two runs (16 of 20 in
`evidence/latency-bridge-1796380887.json`, 9 of 20 completed before an outage in `evidence/aborted/latency-bridge-1796373836.json`):
end to end p50 38 s / p95 42.8 s / max 43 s with the 30 s delay (p50 8 s without it); Base -> Lasna reaction p50 0 s;
Lasna -> Unichain callback p50 3 s / max 4 s; Cron10 scheduling overhead p50 5 s / max 10 s. Full table and clock bias in `docs/JUDGE.md`.
**Finding — events are dropped while a reactive contract is in debt (observed, not in the docs we read):** the
`deploy-phase10-c` Register ran out of lREACT twice during the latency runs (top-ups 0xa9d5b4f1…0d0a 2.5 and 0x86df6e8c…c10b 2;
Watchdog 0xb6ba48e6…c13c 1). Events emitted during the outages were never delivered after the debt was paid: 8 BridgeBurn
(e.g. 0x5b97552a0c023a2173f6b45c573ec8454040cc84e3fab4b01c00a850d9706236, 0x7946fea5ca243db9b5c1111a104596310a176c00dd877280a6d8408f02d4b0b9)
were never seen (`xfers().burnSeen == false`), so never minted; 2 BridgeMint landed on Unichain but `mintSeen == false`.
Register Base supply mirror 1,428 vs chain 1,420. The Register's mirror invariant still "holds" on its own data. The
next dividend on this deployment would be refused by the Payouts' re-verification (safe, but stuck). Not fixed: needs a
replay path (e.g. a bridge function that re-emits a stored burn/mint so the Register — idempotent per transferId — can
catch up) and a redeploy. Recorded in IDEAS. The five-person demo runs were unaffected (their Registers never ran dry
during the runs).

## 2026-12-04 — Recovery of events Reactive drops (v11)
Maris: "Build replay".
**Built:** `KarryrBridge` stores burns; `replayBurn(transferId)` / `replayMint(transferId)` re-emit a stored transfer exactly (original time), permissionless. `KarryrStock.syncHolder(h)` / `syncSupply()` emit the actual raw balance / supply. Register: BridgeBurn/BridgeMint already idempotent per transferId; new `HolderSync` / `SupplySync` handlers adopt the absolute value and record the sync time, and delta handlers skip events dated at or before a sync (order-independent: sync then replay does not double count). +2 subscriptions per chain (23 total). Register 24,470 B (106 B under the limit). `contracts/script/recovery/recover.py` scans every BridgeBurn/BridgeMint, replays what the Register never saw, waits for it, resyncs supply and touched holders, checks mirror vs chain, writes evidence.
**Tests:** 127/127 (Phase11: 9): lost burn never minted then replayed and minted; replay of a seen burn is a no-op; lost mint replayed; supply sync before burn replay does not double count; holder sync then later deltas still apply; a missed issuance stays visible (invariant fails); a dividend after recovery opens and pays right; without recovery the Payout refuses the stale snapshot (SupplyMismatch, no Ack).
**Live proof on v11** (`evidence/deploy-phase11.json`, Register 0xad9a0242e543978AEEB707dCA7003ae5090dFB36, deployed with 0.05 lREACT on purpose):
- Starve (`evidence/starve-*.json`, `contracts/script/scenario/phase11-starve.sh`): issue 100 (0xccac21177319809e126bc7132f2d658e264573f645225eb74370fe5bd7b77daf); a warm-up bridge drove the Register into debt (10057000000000000 wei); 3 bridges while in debt: 0xf5beeff33c7205941af2a9d47ed302f1e53aabf9ff4acee89b1e725d8ce8ad58, 0x0371f8a0d6c6dbde4758a88150dd3f2b149565e7f98c4777721ada156c8b95af, 0x86c779369bb831e73a58779f264c6f4e410ede1ccd54d2a39516d12e85c68483; debt paid (0xd8cad2a7f1177518e765d76081d64f083e01181b38239c4f6d185562362daf32); 2 minutes later burnSeen = ['false', 'false', 'false']; Base mirror 100 vs chain 93.
- Recover (`evidence/recovery-*.json`): 4 replayBurn (0x1ffff1546113ebbe02c807bee9f5e0ec8937807c78f4e9a226e9d3432a5f3399, 0xa28cc9d2e5f0e5e30582ee16e9f115025d535059c246285bec5285c2906d99e5, 0x6016780b0c5143aba7585c82736cfeeec747343b46f27208b1ea4dc504181cd6, 0x1a74cdb0ad9d801820cce91930ceb459f6d0e896aa4192290ddb086cd02be2d6), all seen by the Register; transfers minted; syncSupply + syncHolder. After: mirror Base 93 = chain 93, Unichain 7 = chain 7, invariant holds: True.
- Dividend after recovery: action 1 (0x60652e4e50d4d964c906cade038acdc57c96b403c8f72c1efa0f422aab1d407e) reached state 5 (CLOSED); entitlements 46.5 kUSD on Base (93 shares) and 3.5 kUSD on Unichain (7 shares).
**Gate: PASSED** — events dropped live are recovered by anyone, with no keeper, and the next dividend is correct.
Funding: faucet 0.05 Sepolia ETH -> 5 lREACT (0xa52308ca…c63c8).

## 2026-12-04 — Everything left in the description (v12)
Maris: "build all that is left".
**Built:** cross-chain mandates (`KarryrMandateRelay` Unichain, `KarryrMandateInbox` Base, `KarryrMandateAgent` Lasna: RESERVED → DESTINATION FUNDED → EXECUTED → CONSUMED, or void-then-refund after 3 failed executes — paid exactly once); claims payout destination (`KarryrPayout.setPayTo`); settlement conservation (`settlement()` + `SettlementBalance` per payment); `KarryrEscrow` adapter (income follows the agreement); reinvest price limit (`setReinvestMaxPrice`, fallback to wallet); post-split continuity check before resume (pool price must move by the split ratio within 1%, otherwise no Ack and the chain stays restricted); Watchdog funding alarm (`FundingAlarm` / `OutageEnded`, always-on Cron100 + `SYSTEM.debt`); reverse split tested. Frontend: bridge, portfolio value, upcoming actions, cross-chain mandate opt-in, claims destination, reinvest limit, rate-lock page, issuer funding status and recovery panel. README sources verified (Jupiter, Coinbase B20/Aave, Chainlink); "416 of 1,101" and the DTCC quote not found, attributed to the project's research.
**Not built:** multi-asset Register (contract-size limit), Tailwind (cosmetic). State-name mapping in ARCHITECTURE.md.
**Tests:** 136/136 (Phase12: 9).
**Deploy v12** (`evidence/deploy-phase12.json`): first run stopped on a Lasna DNS failure after the Register; resumed with `contracts/script/deploy-phase12-resume.sh` (addresses read back from the Register's cfg). Register 0x3ec7cdcBAe8ea67e0224543CeD65bDFcFcFb7C09, Watchdog 0xa08F9FA917aC6750AAcf3e600F12970E2433B969, MandateAgent 0xDfb97671865cEb822EE1bB2cC3F103f437AC2B7E, relay 0xdE128f9a720abDAFB42Ddabf2Ed00B78B326dF71, inbox 0x2355aa83859a19f070eddDb3C682Fc2B3A1d9fDd, escrow 0xd880699251d83787A03F6FaF0f0053d6b54d3627.
**Live run** (`evidence/phase12-crosschain-1796396374.json`, `contracts/script/scenario/phase12-crosschain.sh`): Bob (fresh wallet 0x9d93E23536f88A9cf112d45DE9e510015f847DD2) borrowed 100 USDC on Aave on Base (0x2a5135f1f46efa6c3e13874fc0267dedb85ea8487889b81978bc7594bdfaf8db), set a 100% repay mandate on Base (0xe667f76e3291edbf420cb5716cd8a0e2217e2fd22d123e48c43834f35487dd1d), opted in on Unichain (0x971a65dd10052d3196638b7fc091c99c4dffbda1589f7ab821a7e53371343587), received 100 kAAPL on Unichain by bridge (0x2cd862fd8839a856d6bd1307bbb5a1eb4b5167e65f329e04408f727bdcd2b342). Escrow 40 for Dami, income to Dami (0x38bd11704a664a3e0bf5dc6858099d4a145ba6cdc2fb8a399ab0ad3fc01bdc5c); deployer setPayTo a cold wallet (0xb172916e247061a20ccb845a4ac667dcad9b551b1daab6f697577b42f2b686cc). Dividend 1, 0.5 kUSD/share (0xa0d0d947e475c421ec685f2c93940abe322c11a3747d6a843ab07c9f91fefdff); no transactions after it.
- Cross-chain mandate, 3 s end to end: Reserved on Unichain 0x7634f6b0ff74880d4bdb3fa8f0e374a746db926c50287c2092366d91e0c5c3b4 (t=1796396374) → agent steps on Lasna 0x3c76125921cd4e1d2fc2784f4557c05319b372bf747e7157c199ee95fa05aa00, 0x67fb40bd69c29f5198ad6b03497c035467b0db5de3bcef7a3e106544690a3570 → Executed on Base 0xa60d58a8d5e1fcc6549f2c95c0c6f35cf7c6e48719f72395ea95d3735520a20f (t=1796396375) with **Aave Repay 50.000000 USDC** → Consumed on Unichain 0x6d615f938a310cbf429e3b250f5c9c4f3cdd807ff652084b9f65ee1222d33b0f (t=1796396377).
- Bob: 50 kUSD entitlement on Unichain, 0 to his Unichain wallet; Aave variable debt 100 → 50.000008 (interest). Relay float 50 kUSD on Unichain matches the inbox's 50 kUSD drawn on Base.
- Dami 20 kUSD via escrow, escrow contract 0. Deployer's 60 kUSD to its cold wallet. Settlement: Base 80 = 80 paid + 0, Unichain 50 = 50 + 0, conserved.
**Gate: PASSED.**
Funding: faucet 0.05 Sepolia ETH -> 5 lREACT (0x4a27b6b4…7453).

## 2026-12-04 — Multi-asset (kMSFT) and asset registry
Maris: "build what is left".
**Built:** `contracts/script/deploy-asset.sh` (one full stack per asset, by `ASSET_NAME`/`ASSET_SYMBOL`), `KarryrAssetRegistry` on Base, `contracts/script/deploy-registry.sh`, an `?asset=` switch on every app page, Tailwind 4 in the app.
**Deploy kMSFT** (`evidence/deploy-asset-kmsft.json`): Register 0xaDd44518F76a58D84Af9d4811d803b4021715186 (Lasna), issuer 0x684a72819a47C549dAF7A19aB70556da5FA9fb0D (Base).
**Registry** (`evidence/deploy-registry.json`): 0x40Cb3e7933623a9c1F8ff47B641470b05f95Cf84 (deploy 0x2b01e0d9028ffd9433478f82b9a2eaf772cbad725e5ec4f91882612717977602); kAAPL 0xa8995b640faeaceb84097fdff99fd42eafd292c425d1ea1076a8d4e2ef038003, kMSFT 0xd3d48f2658a928509cec725ed51e916efe5272e845577d7962f3a2cc7ab99415. assetCount() = 2.
**Live kMSFT dividend** (`evidence/kmsft-dividend-1796398259.json`): declared 0x36d342d9…ad3f; every holder paid on both chains (Base 610 kUSD, Unichain 550, each settlement conserved). The Register counted only Base's Paid events and stays PAYING (paid 610 of 1160). Register and Watchdog debt read 0. There is no replay for Paid events. demo-five.sh exited early, so the comparison lines were not produced.
**Gate: PARTIAL** — payment correct on both chains; the Register's close did not happen.

## 2026-12-04 — Payment tracking that heals itself
Maris: "Yes, add it" (a way to replay missed payment events).
**Built:** the Register now follows the Payout's cumulative `SettlementBalance(actionId, allocated, paid, outstanding)` instead of per-payment `Paid` events, keeping `paidOn[action][chain]`; any later event or the new permissionless `KarryrPayout.syncPaid(actionId)` (re-emits the cumulative total) brings a Register that missed events up to date, and duplicates cannot double count. Register 24,530 bytes.
**Tests:** 141/141 (Phase14: 2): Unichain payment events lost then `syncPaid` closes the dividend; duplicate events and repeated syncs count once.
**Live:** Maris: "Yes, send 0.05". Faucet 0.05 Sepolia ETH -> lREACT (0x8d69ff815d6b1f13fe5f5e26808f188662d5b51dc7c1fa5d1ea58a501036a6dc), Lasna 1.11 -> 6.36. The registry refuses a second kMSFT, so the fixed stack is a third asset, kNVDA (`evidence/deploy-asset-knvda.json`, Register 0xB2e3988890B992E9fa6A5aA04034A2c868b6D181), registered 0xcb4f191e2fb3b480686e4d1c45a8a90e15b2a7a69d1019af66a3af75ec170a96 (assetCount 3).
Dividend 1 (`evidence/knvda-dividend-1796402389.json`, declared 0x1bfdc42c…f255) CLOSED with Register paid 1160 kUSD = Base 660 + Unichain 500, both settlements conserved. `syncPaid` on Unichain afterwards (0x43e3605c4e6f51dcde2f0ba79441791b2a17a8352f73e86fd4236abd56a16a4c): Register still 1160, CLOSED. demo-five.sh stopped before its comparison step (Alice's bridge landed ~2 h after the record time), so no naive-snapshot comparison for this run. Not shown live: a lost Unichain event healed by syncPaid (no event was lost this time; covered by Phase14 tests).
**Gate: PASSED** for close-out across both chains on the new tracking.

## 2026-12-04 — Full five-person run on the fixed tracking (kTSLA)
Maris: "okay do so" (rerun the demo with the comparison).
**Tests:** 141/141.
**kNVDA reruns failed** (`evidence/knvda-failed-runs.json`): action 2, Alice's bridge landed ~2 h after the record time (machine slept; LEAD did not help); action 3, with the machine kept awake, Alice was on time but the Register was in debt (see the correction below) and the declaration never arrived.
**kTSLA** (`evidence/deploy-asset-ktsla.json`, Register 0x7A0640c97Fb9bAB8686ad47220Cbc60360904387, deposit 1.6 lREACT; registered 0xb83ed90648a5fe8b178d3baef8e4c7bac15a6fe137e60bfaaad52f1c42164241, assetCount 4). Run in `evidence/ktsla-demo-partial.json`:
- Dividend 1 CLOSED, Register paid 1160 = Base 610 + Unichain 550 (the same split that left kMSFT stuck), both settlements conserved.
- Alice: naive snapshot pays 0, KARRYR paid 50 on Unichain. Bob: 50 repaid Aave (debt 100.000002 -> 50.000008). Dami 40 via vesting. Ezra 20 after claiming the gift. Ex-dividend repricing sent.
- Chidi's 10-for-1 split (0x0bce91ea…5f5d) did NOT apply: the Register went into debt during the run (1.6 lasted one run with the fast cron); a 0.2 top-up was sent to the wrong contract (see the correction below) and the split did not resume. The script writes its JSON only at the end, so the partial file was built from its log.
**Gate:** dividend PASSED with full comparison; split FAILED (funding).
Lesson: one demo run costs more than 1.6 lREACT on the Register; deposit at least 3 before a run.

## 2026-12-04 — Split rerun attempt: funding sent to the wrong contract
Maris: "Yes, send 0.05". Faucet 0.05 Sepolia ETH -> lREACT (0xf3c1c0618662ec4ffe7eee1749b135fcc59334333cab77edf1e20b9f6e1a975f), Lasna 0.07 -> 5.32.
**Mistake:** the top-ups to the kTSLA Register (0.2, 0x835366ad…3ba2, and 4.5, 0xbc2f5f2a403c9d05f56e7e8e9f2fc1b6a7757dd467455f8c93fadb8afa4f6b2d) went to `0x…fffFfF.depositTo` instead of the system contract `0x8888…8888` that the Register pays (reactive-lib AbstractReactive.SYSTEM). `0x…fffFfF.reserves(Register)` now reads 4.7 lREACT; the Register has no way to spend or withdraw that, so it is treated as stranded. The debt checks made through `0x…fffFfF` were also wrong (they read 0).
**Corrected reading** via `0x8888…8888`: the kTSLA Register was in debt (0.0062 lREACT), which is why its split stalled; kNVDA is in debt 0.0105 lREACT (its action 3 was dropped for the same reason). Paid kTSLA's debt with 0.7 lREACT to `0x8888…8888` (0x1c0f365b490252617029eaec539f843a394a077fbc164ec84fe3038f858624cd): debt 0, reserves 0.64 lREACT. That is not enough for a full run (one run used more than 1.6), so the split was not rerun.
Note: a Register's native balance always reads 0; its credit is `SYSTEM.reserves(address)` and its debt `SYSTEM.debt(address)` on `0x8888…8888`.

## 2026-12-05 — Split rerun: commit landed, resume blocked by a dropped Ack
Maris: "Yes, send 0.05". Faucet 0.05 Sepolia ETH -> lREACT (0x74fccb734caa0a9897c678ba6f91932e4832116f3121e03f36aabdfa054f0b95), Lasna 0.11 -> 5.36. Deposit 4.2 to the kTSLA Register through `0x8888…8888` (0x12f9611d…ac76): reserves 0.34 -> 4.53, debt 0 (checked).
**Rerun** stopped in setup: `IsPaused`. Split 2 from the earlier run was stuck in COMMITTING with 1 of 2 acks.
**Finding:** both chains had committed it (stock multiplier 1e19 on Base and Unichain); Unichain's commit Ack was dropped while the Register was in debt, so the Register never sent resume and both stocks stay paused. The Watchdog was in debt too (0.0057) and had turned its cron off; funding it with 0.5 lREACT (0x1b0e6ce8…94d6) did not bring a resend.
**Fix:** `KarryrControl.reAck(commandId)`, permissionless, re-emits the Ack of a command that chain already executed; the Register ignores repeats. Test `Phase6.test_commitAckLost_reAckResumes`: Unichain's Ack lost, Register stuck in COMMITTING, reAck (twice) -> RESUMING -> DONE, both unpaused, multiplier applied once. **Tests 142/142.**
**Not live:** kTSLA's deployed Control predates reAck, so its split stays stuck. A fresh stack and full run need more lREACT/Sepolia ETH than the deployer has.
Lesson: every Reactive contract on the path (Register, Watchdog) must be funded for the whole run including idle cron time, and checked via `0x8888…8888.reserves/debt`.

## 2026-12-05 — Funding guard before live runs
`demo-five.sh` now refuses to start unless the Register (>= 3 lREACT) and Watchdog (>= 1 lREACT) have no debt and enough credit at `0x8888…8888` (`MIN_RESERVE`, `MIN_RESERVE_WD`). Checked: it refuses the kTSLA stack (Watchdog 0.34).

## 2026-12-05 — Full five-person run with split, end to end (kAMZN)
Maris sent 0.40 Sepolia ETH to the deployer. Faucet 0.15 -> lREACT (0x5434b4a92313a30d6aae6980d3e7f6148c959170c76daf1b9f255a94329cfc22), Lasna 0.65 -> 16.40.
**Deploy kAMZN** (`evidence/deploy-asset-kamzn.json`, Register 0xcDacd5D32B0B8e4b59e4331eeA51b321bE3b1D4B) with every fix (`syncPaid`, `reAck` checked in deployed bytecode); deposits via `0x8888…8888`: Register 8, Watchdog 2 (1.99 after setup), agent 1. Registered in KarryrAssetRegistry (assetCount 5).
**Live run** (`evidence/demo-five-1796426699.json`): the session was interrupted mid-run but the script kept going and finished.
- Dividend 1 CLOSED, 1320/1320 kUSD. Alice: naive snapshot pays 0, KARRYR paid 50 on Unichain. Bob: Aave debt 100.000002 -> 50.000008. Dami 40 via vesting. Ezra 20 after claiming. Ex-dividend repricing sent.
- Chidi's 10-for-1 split DONE: multiplier 1e19 on Register, Base and Unichain; both stocks unpaused. KARRYR collateral value 10,000 -> 10,000 kUSD and liquidation reverted; the naive market's value 9,950 -> 995.
- Invariant holds. Register reserves 5.90 lREACT after the run (about 2.1 used).
- Mistake: I restarted the script thinking the first copy had died; the duplicate declared dividend 2, which the Register refused (reason 1, overlapping dividend) — the guard working. Duplicate stopped.
**Gate: PASSED** — dividend, cross-chain payment tracking, ex-date and split complete live on one stack.

## 2026-12-05 — Website walk-through in a browser
Maris: "open the website in ur browser and test everything". Every page opened on kAMZN. Worked: Ledger (1,640 + 1,200 + 0 = 2,840 ✓), Holder lookup of Alice (1,000 kAMZN on Unichain, bridge minted, dividend 50), Issuer actions (dividend closed 1,320/1,320, split done with all six steps acked, funding OK), Evidence (kAMZN run, 53 transactions resolved to chains), Rate lock, Demo control.
**Fixed:** report link ignored the selected asset (downloaded kAAPL's report); menu links dropped the selected asset; Holder labels said kAAPL for every asset; "Connect wallet" did nothing without a browser wallet (now says so and shows connection errors).
**Not tested:** signing transactions from the site. The test browser has no wallet, and I cannot enter a private key; this needs a person with MetaMask.

## 2026-12-05 — New landing page and consumer dashboard
Maris asked for a landing page explaining KARRYR (including how Reactive Omni is used) and a dashboard normal users can understand, in the spirit of legend.xyz (original design, not a copy).
**Built:** `/` landing (hero with Alice's live result, the problem, the five people, how Reactive runs it: subscriptions, callbacks, cron, watchdog, lREACT fuel; live numbers from the kAMZN Register; who it is for). `/app` dashboard: stock picker, connect wallet or paste an address, health pills (books balance, robot fuelled), what you own per chain, dividends received (read from each dividend's payment record, no log-range limit), the company's actions in plain words, three action cards (move shares, send dividends elsewhere, auto-repay loan) and a glossary. The technical pages moved under "Advanced" (`/ledger`, `/holder`, `/issuer`, `/rates`, `/evidence`, `/demo`), URLs unchanged except the old ledger is now `/ledger`.
**Checked in the browser:** landing, dashboard empty state, Alice (1,000 kAMZN, 50 kUSD received, dividend #1 on Unichain), every route 200.
**Found while checking:** the kAMZN Watchdog had used its 1.99 lREACT in about a day and was in debt (0.00088); refuelled with 2 lREACT (0x6d685239affb445ac8fbfc5353a0eaa8a10cb045de70b74a09c56249708fb5a5).
**Funded a tester wallet** (0xEB274174A7C6d55B4818dAb5b6E7710F8030Bc96) for website testing: 0.01 ETH Base (0x000d1a51…eff2), 0.002 ETH Unichain (0xb91a2284…5d64), 100 raw kAMZN (0xac08f511…8460).
**Not tested:** the dashboard action cards with a real wallet signature.

## 2026-12-05 — Advanced pages restyled to the light site look

- Why: the Advanced pages (/ledger, /holder, /issuer, /rates, /evidence, /demo) still used the old style and turned dark when the visitor's system was in dark mode (a `prefers-color-scheme: dark` rule in globals.css).
- Removed the dark-mode rule; the `.adv` styles now use the same palette as the landing page and dashboard (#f4f3ef / #16181d, rounded cards, pill buttons).
- The Advanced layout now uses the shared site top bar plus a light sub-menu (page links and stock switch). The top bar on app pages gains a "My dashboard" button.
- Checked: `npm run build` passes; all routes return 200 on https://karryr.vercel.app; /ledger and /holder viewed in the browser with dark mode emulated and render light.

## 2026-12-05 — Wallet picker

- Why: "Connect wallet" always opened whichever extension had taken `window.ethereum` (Zerion on the tester's Edge), with no way to choose MetaMask.
- `web/src/lib/wallet.tsx`: new `WalletPicker` lists every wallet that announces itself in the browser (EIP-6963, `multiInjectedProviderDiscovery`), with name and icon; the generic injected wallet is the fallback when none announce. New `ConnectedBadge` shows the connected wallet and a "Change" button (disconnects so another can be picked). The dashboard and the Advanced pages both use it.
- Checked: build passes; deployed; in the browser, two wallets announced via EIP-6963 events (MetaMask, Zerion) both appear in the "Choose a wallet" list.
- Note: Zerion's "unable to simulate … server response 403" warning on the bridge transaction comes from Zerion's own simulation service, not from KARRYR's contracts.

## 2026-12-05 — KARRYR Guard (cross-chain drain alarm): contracts and tests

- Ask: if money is being drained on one chain, stop it before it reaches the others (e.g. the same dividend on both chains).
- Finding that shaped the design: the deployed Payouts cannot be changed and their Controls accept callbacks only from their own Register, so the guard needs a new stack with the freeze switch built in. Existing stacks (kAAPL…kAMZN) are not protected.
- `src/reactive/KarryrGuard.sol` (Lasna): subscribes to kUSD `Transfer` out of each chain's Payout (topic1 filter = the Payout), and to the Payout's `Paid` and `Funded`.
  - Rule 1: an outflow not covered by `Paid` announced earlier in the same tx → alarm.
  - Rule 2: the `Paid` total for an action on a chain is more than `Funded` → alarm.
  - Alarm → `freeze` callback to the gate on EVERY chain (once per offending tx, 300k gas). It never moves anyone's funds: freezing is the safe response.
  - An optional extra holder (no Paid events) can be watched too: any outflow alarms.
- `src/shared/KarryrGuardGate.sol` (each chain): `freeze` only from the Guard via the callback proxy; `release` only by the issuer (owner).
- `KarryrPayout`: `setGate` (owner, once); `_pay` reverts `Frozen()` while the gate is frozen. `Paid` is now emitted BEFORE the cash moves (the Register follows `SettlementBalance`, unchanged).
- `src/base/KarryrDrillVault.sol`: deliberately vulnerable (`exploit()` has no access control), for the live drill only.
- Documented limits: assumes logs of one tx arrive in order; a Guard in debt can miss a `Paid` and then alarm on the next outflow (fails safe: frozen until the issuer releases); a Register pay command arriving while frozen is not acked (holders can `claim` after release).
- Tests: `test/Phase15.t.sol` (7). A normal dividend paid on both chains and holder claims (including `payTo`) raise no alarm. A drain on Base freezes both chains and Unichain's money is untouched; after release bob is paid. The drill exploit freezes. Two outflows in one tx send one freeze per chain. Overpayment alarms. Only the Guard freezes; only the owner releases or sets the gate. Full suite 149/149.
- First run failed: a 200k freeze gas limit left ~19k after the proxy's measured ~181k overhead; raised to 300k.
