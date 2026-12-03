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
