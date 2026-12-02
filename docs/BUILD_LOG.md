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
