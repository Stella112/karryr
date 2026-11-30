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
