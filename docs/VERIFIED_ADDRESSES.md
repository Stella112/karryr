# Verified addresses

Checked 2026-11-30 with `cast chain-id`, `cast code`, `cast call`. "Bytes" = deployed bytecode length.

## RPCs
| Chain | RPC | `cast chain-id` |
|---|---|---|
| Reactive Lasna | https://lasna-rpc.rnk.dev/ | 5318007 ✅ |
| Base Sepolia | https://sepolia.base.org | 84532 ✅ (public RPC; URL not in brief, confirmed by chain id) |
| Unichain Sepolia | https://sepolia.unichain.org | 1301 ✅ (public RPC; URL not in brief, confirmed by chain id) |

## External contracts
| What | Chain | Address | Bytes | Status |
|---|---|---|---|---|
| Reactive callback proxy | Base Sepolia | 0x476F44b11F5C942c58f4c8E3d0300E5710743585 | 218 | ✅ code present |
| Reactive callback proxy | Unichain Sepolia | 0x775c9B990ADe401060B78D0e98684eEf8d2466C1 | 218 | ✅ code present |
| Reactive SYSTEM (from lib `AbstractReactive.sol`) | Lasna | 0x8888888888888888888888888888888888888888 | 239 | ✅ code present |
| Aave v3 Pool | Base Sepolia | 0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27 | 1853 | ✅ code present (proxy) |
| Aave test USDC | Base Sepolia | 0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f | 3981 | ✅ symbol USDC, 6 decimals |

### Aave USDC reserve (`getConfiguration`)
active=1, frozen=0, borrowingEnabled=1, paused=0, decimals=6, LTV=8250 → **active and borrowable** ✅

## Library constants (from reactive-lib-omni source)
- `SYSTEM` = 0x8888888888888888888888888888888888888888 (`src/base/AbstractReactive.sol`)
- `REACTIVE_IGNORE` = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad
- Cron topics / emitter: not in the library; taken from https://dev.reactive.network/reactive-contracts and confirmed on Lasna (2026-11-30, blocks 9630804–9631104).

## Cron (Lasna)
Emitter `0x0000000000000000000000000000000000fffFfF` (LEGACY_SYSTEM_ADDR), 22151 bytes ✅. topic1 = Lasna block number, data empty. Subscribe with chainId = `block.chainid` (docs example).
| Topic | topic0 | On-chain check (logs / 300 blocks) |
|---|---|---|
| Cron1 (~1 s) | 0xf02d6ea5c22a71cffe930a4523fcb4f129be6c804db50e4202fb4e0b07ccb514 | 301 ✅ |
| Cron10 (~10 s) | 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687 | 30 ✅ |
| Cron100 (~2 min) | 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70 | 3 ✅ |
| Cron1000 (~17 min) | 0xe20b31294d84c3661ddc8f423abb9c70310d0cf172aa2714ead78029b325e3f4 | docs only, UNVERIFIED on-chain (window too short) |
| Cron10000 (~3 h) | 0xd214e1d84db704ed42d37f538ea9bf71e44ba28bc1cc088b2f5deca654677a56 | docs only, UNVERIFIED on-chain |

## Funding / faucet (from https://dev.reactive.network/economy and /reactive-mainnet)
- Fund reactive contracts with `SYSTEM.depositTo(address)` (settles debt first, then reserves). Plain transfers do NOT settle debt. Not yet called on-chain → UNVERIFIED until first use.
- `coverDebt()` is our own wrapper around `_coverDebt()`; not on SYSTEM.
- `--value` at deploy needs a payable constructor.
- Faucet `request(address)` payable, 1 ETH → 100 lREACT, max 5 ETH per tx: Ethereum Sepolia 0x9b9BB25f1A81078C544C829c5EB7822d747Cf434, Base Sepolia 0x2afaFD298b23b62760711756088F75B7409f5967 (docs only; bytecode not yet checked).
- Lasna explorer: https://lasna.reactscan.net/

## KARRYR deployments
### Phase 0 probe (2026-11-30) — same address on all three chains (deployer nonce 0)
| Contract | Chain | Address | Deploy tx |
|---|---|---|---|
| ProbeOrigin | Base Sepolia | 0x022317C3B228e694AdFfFDf57fDBD29E6f4Ac0B2 | 0x832fe68cc64e03e7d5338a78d483e8d25fd7028fca38b664f0079ed8bb8c3e55 |
| ProbeDest | Unichain Sepolia | 0x022317C3B228e694AdFfFDf57fDBD29E6f4Ac0B2 | see broadcast; `_CALLBACK_SENDER` read back = reactive ✅ |
| ProbeReactive | Lasna | 0x022317C3B228e694AdFfFDf57fDBD29E6f4Ac0B2 | 0xb00f0c0f8f44762c5884a811c529fe4c2f55e7ea0103e1a25bc15d319bfd53d7 |
- `SYSTEM.depositTo` confirmed working: tx 0x01e45074665872d7abd96525bc2747946f793a89215a35061d522ccb2c889021 (2 lREACT; contract debt 0 after).
- Deployer: 0xd76fd4ED9A8FF2CC31CaFd5B6fBeB280925Bb235 (testnet only).

### Phase 1 (2026-11-30) — full record in `evidence/deploy-phase1.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrRegister | Lasna | 0xa1B9129569908BbD7a2894161b087153Fc3f8902 |
| KarryrControl | Base Sepolia | 0xd814908BDeB9328ABfE65Fedf32fE8Ea47F31417 |
| KarryrStock (kAAPL) | Base Sepolia | 0xCE9fCCF3FADB08b0d5D83Cf3AF7c6a71DC52CC78 |
| KarryrBridge | Base Sepolia | 0x683148597bD201cA6EFCCa5718D202a6ab248d94 |
| KarryrControl | Unichain Sepolia | 0x9b9FDaAF94733C2B6Ef36d7a8047197b9448Cf2c |
| KarryrStock (kAAPL) | Unichain Sepolia | 0x7b54913A39F5A98654e2d9C38D63cfD426f5129b |
| KarryrBridge | Unichain Sepolia | 0x78BE12bFa211bC017FaC12d74642C64Fd01E5A8A |
Both Controls' `_CALLBACK_SENDER` read back = Register ✅. Register funded via depositTo (tx 0xda2578109b296ca89dea2832648991ed3be67dbfad2b63290cb2a000a02a79b2), debt 0.
Unused: two orphaned KarryrControl deploys on each of Base/Unichain from failed script runs (deployer nonces 7–8 Base, 1–2 Unichain); not referenced anywhere.

### v10 — CURRENT (2026-12-04): three fresh deployments of `contracts/script/deploy-phase10.sh`

**v10-c** — **current** (`deploy-phase10.json`): demo run 2 and the latency runs

| Contract | Chain | Address |
|---|---|---|
| KarryrRegister | Lasna | 0xCC1bF560103AF20f8bAAdc35945Ac44f02868947 |
| KarryrWatchdog | Lasna | 0x303f9645B1daCfE3A1Ea29BFbB3997c032759799 |
| KarryrIssuer | Base Sepolia | 0x66D09390ecb0a58a93304601de774E3c059e1f2e |
| control | Base Sepolia | 0x7087c47b53E5251b695635c1a87fa46bF0256243 |
| stock | Base Sepolia | 0xe8A548b7F4751D964D4A82965f9DEC0407CfD5b3 |
| bridge | Base Sepolia | 0x49dFD33608cd71c8190Fa48f01f004E414dA0460 |
| kusd | Base Sepolia | 0xda748Ea0FDb4bB7f08aB45dcE643504AA2Acc32c |
| payout | Base Sepolia | 0x16d269c58941037E4d5D5Ca5C5C60449caF8ed91 |
| lending | Base Sepolia | 0x484BE6c61479e3263b608B426582C2226e220901 |
| control | Unichain Sepolia | 0xd44b52acC35Fc72Cc3B7f352af85B342943324E4 |
| stock | Unichain Sepolia | 0x3972603372863525A8718795de59E01B8ccc2547 |
| bridge | Unichain Sepolia | 0xb8ceB216f7b2ebBF448AfcB88bA957A8399f96e7 |
| kusd | Unichain Sepolia | 0x89DF0677426ea1A879e5bb11D4DEbA4ce80b8116 |
| payout | Unichain Sepolia | 0x32a7C69f9852AaBe6Dc4e15c62AF2f943fddd63b |
| lending | Unichain Sepolia | 0xC6a4Ba3378C0E312713FbD36b6cc316D5DA91599 |
| pool | Base Sepolia | 0x2dE520075ed1D632efEdf0366569c03340cC3Fdb |
| orders | Base Sepolia | 0xA7937B33Ac9C849D21a2469d4a097123DE147985 |
| alerts | Base Sepolia | 0x895EC203A3603369F3cc5b8FAcbA5A09C1963dC3 |
| optionsBase | Base Sepolia | 0x344F2c103f96DE0061f254471593c2042Ec38106 |
| naiveLendingControlMarket | Base Sepolia | 0xFD366b64F946D82359bDC00Aa39Ea25074478849 |
| poolUni | Unichain Sepolia | 0x428206Ff0a220600a90903A69F53606DD61Ac911 |
| ordersUni | Unichain Sepolia | 0xc21E316D76A4F8B5CA7E3DB8f5D77169cc915016 |
| alertsUni | Unichain Sepolia | 0x69f01E6aBC7a99815819c62B954fE4F63521543f |
| optionsUni | Unichain Sepolia | 0x0CE49eacc89F06fB4473E94583310B3E501F9Dc9 |
| vesting | Base Sepolia | 0x6511041ff8DC7948c43d7D5333D877Af02efaaeC |
| claimLink | Base Sepolia | 0x4b30E5e69Cf5D2816FF7da6A510b93Ec79B5537c |
| vault | Base Sepolia | 0x0205E47c1Ab554f350b2528F0274b62a5b7A2F79 |
| mandates | Base Sepolia | 0x639FA412E073FaF486e9aD516c5B6a89c7c879f2 |

**v10-b** — demo run 1

| Contract | Chain | Address |
|---|---|---|
| KarryrRegister | Lasna | 0x9683F7a2671aa27a8391B799183B0D5B3aB92221 |
| KarryrWatchdog | Lasna | 0x4E44ce0C16245Cd19432bF3E3a6835d7C251890b |
| KarryrIssuer | Base Sepolia | 0x615290596A0A6587458861063a147764639CF635 |
| control | Base Sepolia | 0x9c69E5430Da82E44B60510257c43Baf52E93a44E |
| stock | Base Sepolia | 0xb4C1D7d82c0aA0A48CB9b66Ab978F187043933d7 |
| bridge | Base Sepolia | 0x16b3223Cfd00E7eFb8a979A741BB4DCa90916814 |
| kusd | Base Sepolia | 0xCbC3Fb60CAdFDfD0eF3185Db71c75C6bb7448035 |
| payout | Base Sepolia | 0x3f9203706a43263F39f7eeDb1eb107B8A72290D6 |
| lending | Base Sepolia | 0x97B0ae11dae71d5544e1475969A9ac55070c5837 |
| control | Unichain Sepolia | 0x309469CaFB5d919a119B63d70fB6e6b1A7664899 |
| stock | Unichain Sepolia | 0xE8aB1ec0a6ea6350c41Dd1aE194Ced4d0cADa56c |
| bridge | Unichain Sepolia | 0xD630C9578e82ACCDeeae1ceFde356cB982f7C4Ea |
| kusd | Unichain Sepolia | 0x093F83C689ab16C65F3202615De1DDecA0625AfF |
| payout | Unichain Sepolia | 0xa3a462F61b05dDC391F03Ac8e51c6744aFCccc5e |
| lending | Unichain Sepolia | 0x62563660dF76A58248CA2aDc2eDa2cF17a02f578 |
| pool | Base Sepolia | 0x0f3dC4363F2ecC39626e3e1A59f9D4CB2f03eF01 |
| orders | Base Sepolia | 0x304228395A2e0761c2DA97FCC79F717D7D24D79c |
| alerts | Base Sepolia | 0xCc5f48759F8418b1f540465D9C935df2218F948A |
| optionsBase | Base Sepolia | 0xAa6bC118Eed5622De921Edfb49dbed1Df245f5C2 |
| naiveLendingControlMarket | Base Sepolia | 0xf00734E7d2413fe39028AE16eDE3eE6779989c37 |
| poolUni | Unichain Sepolia | 0xd71e8115B51D1fC2C1D96D2e5CB30400F43C2bE7 |
| ordersUni | Unichain Sepolia | 0x53BF59e41fA5a3D50aAb68bcd9d518da96C2dF8e |
| alertsUni | Unichain Sepolia | 0xA6c708230D18099f4f75410A11dB68687423596D |
| optionsUni | Unichain Sepolia | 0x0361018dc49C184Fca5dA384C222D8138e5b89f4 |
| vesting | Base Sepolia | 0x73fa0c7cb9f4ce933DFaF3edEbCe31D1f8f387e3 |
| claimLink | Base Sepolia | 0x240F46847EEf2775341028582847dc0CdFee25bc |
| vault | Base Sepolia | 0x1701649a7E78078E0E7fe92adC257004435eee41 |
| mandates | Base Sepolia | 0x79F9181Fb2B9a5F227E95770Fa0D62E1Bfb48450 |

**v10-a** — dividends 1–4 and the refused dividend 5 (20-beneficiary cap)

| Contract | Chain | Address |
|---|---|---|
| KarryrRegister | Lasna | 0xf4955efAfd9962ddd9c32f9F33dB425210985241 |
| KarryrWatchdog | Lasna | 0xf1DfD7850251842B0C0bb170370aff89576be24E |
| KarryrIssuer | Base Sepolia | 0xDaC920257D4b58Bf0C1bC5f656F2D030c1E43C45 |
| control | Base Sepolia | 0x9d4C125e134e30953A24e7beb48e8bbA7253c36B |
| stock | Base Sepolia | 0xf769Cde77a67d5A882C912384118c72ED6963435 |
| bridge | Base Sepolia | 0xeBc9C57cc4F3C42A18066018270cDfeDb163ABAf |
| kusd | Base Sepolia | 0x621488E22A0829a2b6C4BA2Dbd30201230b443ee |
| payout | Base Sepolia | 0x6726E5105Cf49628BF01348d728e2a31026D2E3e |
| lending | Base Sepolia | 0x2e0f32a47e6eAaA44569c7a1E6E57D39dA5084a0 |
| control | Unichain Sepolia | 0x6A74827eAEF1d08b0c9F83375B7c92C0d7D51B7A |
| stock | Unichain Sepolia | 0x93F7108681d330Afb1C78E85ba4B6BC57e7522Aa |
| bridge | Unichain Sepolia | 0xe7A77e66e51198b254A5339e2367170CD919E9Cb |
| kusd | Unichain Sepolia | 0xB2e3988890B992E9fa6A5aA04034A2c868b6D181 |
| payout | Unichain Sepolia | 0x38FF35A6646D3302E86128114d1Be554115e871F |
| lending | Unichain Sepolia | 0xBA2e321ca727a7Df2e8552d5E00aeecc39f4DF39 |
| pool | Base Sepolia | 0xFFfB5DcBB907Ae921c0E64CE232EEe854c020De8 |
| orders | Base Sepolia | 0xDA61e0481c214bF1ed48032485B9c6508CF736D4 |
| alerts | Base Sepolia | 0x58047562cFF61097c2437Ba1b64d543427401356 |
| optionsBase | Base Sepolia | 0xc14229995AD6432857Bab8D6F135790226899B8d |
| naiveLendingControlMarket | Base Sepolia | 0x1B6F39Ee58d015c4a56022C8848470dCc4018f60 |
| poolUni | Unichain Sepolia | 0x8aFdE307337Dc1b9bEbb1377Fc0A77b0E354693d |
| ordersUni | Unichain Sepolia | 0x13687c4D333b79C35b77668aBa932FFC4A0453b4 |
| alertsUni | Unichain Sepolia | 0x1f196eC043a2aE5859A363FbA16d59AdCC0F894A |
| optionsUni | Unichain Sepolia | 0x7A0640c97Fb9bAB8686ad47220Cbc60360904387 |
| vesting | Base Sepolia | 0xd4585334C8B58913C474f8D27D8C1a6564867409 |
| claimLink | Base Sepolia | 0x331E43CB434934d7dddb95c10d7f4F8aD455479b |
| vault | Base Sepolia | 0x22bBb94d52c6889b2A0dC065548866AFc108D1EF |
| mandates | Base Sepolia | 0x977B4197Bd779A6e8eFEa7924307f5E9512c0661 |

All verified with `cast code` after each deploy (29 contracts, all non-empty); split targets read back 5 on each chain; Register.isCustodian true for vesting, claim link, vault; Register.watchdog read back.

### P2 netting (2026-12-04) — `evidence/deploy-phase9-netting.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrCashNet (float 1,000 kUSD) | Base Sepolia | 0xb6246DD357bd9961997F3C561536fFC27FA16502 |
| KarryrCashNet (float 1,000 kUSD) | Unichain Sepolia | 0xaA23dC032d3355f74C84a779Ad4C3867f70F4fD2 |
| KarryrNetAgent | Lasna | 0xf79D9ef0E0a481EEC5595f05DDaB7cdB32815a6E |
Verified live: the agent's settle callbacks were accepted on both chains (BatchSettled). Uses the v8 kUSD on each chain.

### P2 rate swap (2026-12-04) — `evidence/deploy-phase9.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrRateSwap (ERC-721 positions kRATE) | Base Sepolia | 0xF7C50152de168d4fc03769045F5D51De2fe16646 |
| KarryrRateAgent (calculation agent) | Lasna | 0xF3D5859526139ad60a4B4d8cdAca060dC2E735E4 |
Both verified live (deploy txs in the json; the agent's callbacks were accepted by the swap). Uses the v8 kUSD for margin.
Aave `ReserveDataUpdated(address,uint256,uint256,uint256,uint256,uint256)` topic0 0x804c9b84…897a verified on the Base Sepolia pool (USDC reserve, topic1 = reserve address, roughly every 40–80 s on 2026-12-03).

### Phase 8 v8 — superseded (2026-12-03) — full record in `evidence/deploy-phase8.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrRegister | Lasna | 0x046c74B3fcfD2734dca9ac0c87bc1f50090A259B |
| KarryrWatchdog | Lasna | 0xb77726402a3daA01fd683b0336bBC057e88f77bA |
| KarryrIssuer | Base Sepolia | 0x0b8D74BB01dFd910F898D5b2dc9f0016AC27736e |
| KarryrMandates (repay / reinvest / savings) | Base Sepolia | 0xFd0b23752f5Aa4EDB74CF6a7C950Da5B645BFfec |
| KarryrUsdRouter (DEMO 1:1) | Base Sepolia | 0xdE128f9a720abDAFB42Ddabf2Ed00B78B326dF71 |
| KarryrPool (DEMO) | Base Sepolia | 0x1209AAB963C4385c0428b7173e71AAAb845bE2c7 |
| KarryrOrders (DEMO) | Base Sepolia | 0x43355723789CE57D38E523D837f8305a21BDc280 |
| KarryrAlerts (DEMO) | Base Sepolia | 0xE239F2919A06C4E19a89eBfaf7bcA1fB981BA6DF |
| NaiveLending (CONTROL market, not KARRYR) | Base Sepolia | 0x5f7AcC1Cb9ba61A535D63D32AfC4Ad0d6A79eee5 |
| KarryrVesting | Base Sepolia | 0x3045d98562a6104ea695d32B6e5EF95DDDa4DB6b |
| KarryrClaimLink | Base Sepolia | 0x5b9b691C1AdB6cDD817822AfC10A21d31E4aF732 |
| KarryrVault (vkAAPL) | Base Sepolia | 0x631CC1362e58762cc2bdBf4662B88d8A6B13a996 |
| KarryrControl | Base Sepolia | 0xA846757e9D02b3016E2decBA516c12D334155E3D |
| KarryrStock (kAAPL) | Base Sepolia | 0x0e125675846FB375728449b2118EB7Da4C7bcC15 |
| KarryrBridge | Base Sepolia | 0x3D432aCC5af545cC6b72af91AbE3591B548B2FfB |
| kUSD | Base Sepolia | 0xc0cbe7Adaa9bE7BeaFC2D5279aaf25D87C00B3c6 |
| KarryrPayout | Base Sepolia | 0xD442a93cb0737172559175e1AB0811cd9531BC6d |
| KarryrLending | Base Sepolia | 0xDb39cCfEeE4F7e65369a17f9feD3e8E78A510053 |
| KarryrControl | Unichain Sepolia | 0xa08F9FA917aC6750AAcf3e600F12970E2433B969 |
| KarryrStock (kAAPL) | Unichain Sepolia | 0xD67EAd389D674bcd243682D7e3c4f42E087A29e9 |
| KarryrBridge | Unichain Sepolia | 0x4E08bA384CA6F6b6F876468fC81e81CBD384B77a |
| kUSD | Unichain Sepolia | 0x0f41dadCBf83fAb6DeC36342b6229F38baF81236 |
| KarryrPayout | Unichain Sepolia | 0x27AbC1c38Aa1B4e8936C7904c41A8D7aCF9B7fFa |
| KarryrLending | Unichain Sepolia | 0x91A9Ba6d8E56c4597B108e2E84E08908de70190B |
All 24 verified with `cast code` (non-empty). `KarryrMandates.reinvestPool()` read back = KarryrPool.

### Phase 7 v7 — superseded (2026-12-03) — full record in `evidence/deploy-phase7.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrRegister (Rights adapters) | Lasna | 0x37DeA27621f845f4e88807466CB66ad0B881B1bF |
| KarryrWatchdog | Lasna | 0x647b648e5c05fD4cA1E5BA3BD27248B553d6f462 |
| KarryrIssuer | Base Sepolia | 0x69f01E6aBC7a99815819c62B954fE4F63521543f |
| KarryrMandates | Base Sepolia | 0x1A4D4e4ff38cCbA7717e484D5c8811E4c263eA08 |
| KarryrUsdRouter (DEMO 1:1) | Base Sepolia | 0x441B2831e9fc5A70fe2a573d776cE322bF7186e1 |
| KarryrPool (DEMO) | Base Sepolia | 0x0CE49eacc89F06fB4473E94583310B3E501F9Dc9 |
| KarryrOrders (DEMO) | Base Sepolia | 0x23eCABf80067e3181898eF463f8b29191A7288aA |
| KarryrAlerts (DEMO) | Base Sepolia | 0xE0EcE1d4254555DCc37c6191f496bDB1c707A11a |
| NaiveLending (CONTROL market, not KARRYR) | Base Sepolia | 0x2aEdb2e6032B4d8d0F1A6746a6460FcC293c498e |
| KarryrVesting | Base Sepolia | 0x929559e68C40ECc016BB6Da9F020809fCE066A7e |
| KarryrClaimLink | Base Sepolia | 0xE416556529b04334ECF4Bd56A424f0b7d93784d7 |
| KarryrVault (vkAAPL) | Base Sepolia | 0x8ac7d819B7a7835E4Eb9b8d6d18E2BA37B75B779 |
| KarryrControl | Base Sepolia | 0xb8ceB216f7b2ebBF448AfcB88bA957A8399f96e7 |
| KarryrStock (kAAPL) | Base Sepolia | 0x89DF0677426ea1A879e5bb11D4DEbA4ce80b8116 |
| KarryrBridge | Base Sepolia | 0x32a7C69f9852AaBe6Dc4e15c62AF2f943fddd63b |
| kUSD | Base Sepolia | 0xC6a4Ba3378C0E312713FbD36b6cc316D5DA91599 |
| KarryrPayout | Base Sepolia | 0xf4399d80F6452549d1DC208E0319fFCb63fc4399 |
| KarryrLending | Base Sepolia | 0x2af67D2B6c40Ce3a7D3f66c254B0015DAba370d4 |
| KarryrControl | Unichain Sepolia | 0x11498b6424c9681D46AE562d9C0c49d0F7456E58 |
| KarryrStock (kAAPL) | Unichain Sepolia | 0xad9a0242e543978AEEB707dCA7003ae5090dFB36 |
| KarryrBridge | Unichain Sepolia | 0x8A7a9fDb83b73191506b2b8685C22310c89c39dd |
| kUSD | Unichain Sepolia | 0x3A528E87C86E2302D309A75A75571471Cd2D39C1 |
| KarryrPayout | Unichain Sepolia | 0x8C3c08fEa67e2eC7d5De668F1275E4D8ce51c376 |
| KarryrLending | Unichain Sepolia | 0x27b00F7Ce79ac571Ec89A30645fdc5C86D0C876D |
All 25 verified with `cast code` (Register 23,340 B). `Register.isCustodian(84532, adapter)` read back true for vesting, claim link and vault (addCustodian txs 0xe33a8a76ddf995b7600c52e878d72b5078540aed13b7eab4f112c7b542438812, 0x798d678b180a1cd2d2e86b81d4e342a65ec73eaeef3a57e5b12cc956c380f063, 0xbf609942bb5c3e3961d33569d2e9b2af133ada0494615bcbe9eecbfdee781f23).

### Phase 6 v6 — superseded (2026-12-03) — full record in `evidence/deploy-phase6.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrRegister (KARRYR Sync) | Lasna | 0xDCA8ACcA65138Fdf245b7b516bd52Aa67B2bF9b3 |
| KarryrWatchdog | Lasna | 0xf72112C5A6DE7Ed3ab77159e23f8eA7A7B560316 |
| KarryrIssuer (abortSplit) | Base Sepolia | 0x60995448d990A0E0B36b10558eb7C9F473cDdfFd |
| KarryrMandates | Base Sepolia | 0x141903F078eaACcb5f6266851F483160f984343c |
| KarryrUsdRouter (DEMO 1:1) | Base Sepolia | 0xA47Bab8889bB95798351B6ac23bBC78747A19D5D |
| KarryrPool (DEMO) | Base Sepolia | 0x0BE988da0823cA9221Fa17622Be558454a20834f |
| KarryrOrders (DEMO) | Base Sepolia | 0xD766ef1C64C2C1CF9A62002459d6da8DD0eCCA19 |
| KarryrAlerts (DEMO) | Base Sepolia | 0x309469CaFB5d919a119B63d70fB6e6b1A7664899 |
| NaiveLending (CONTROL market, not KARRYR) | Base Sepolia | 0xE8aB1ec0a6ea6350c41Dd1aE194Ced4d0cADa56c |
| KarryrControl | Base Sepolia | 0x48347d6261d20501502B68A3D28A2631F80b8D66 |
| KarryrStock (kAAPL) | Base Sepolia | 0x8aFdE307337Dc1b9bEbb1377Fc0A77b0E354693d |
| KarryrBridge | Base Sepolia | 0x13687c4D333b79C35b77668aBa932FFC4A0453b4 |
| kUSD | Base Sepolia | 0x1f196eC043a2aE5859A363FbA16d59AdCC0F894A |
| KarryrPayout | Base Sepolia | 0x7A0640c97Fb9bAB8686ad47220Cbc60360904387 |
| KarryrLending | Base Sepolia | 0x22903A74d5e4eaDF99c4B1F62e8b63Bd32e27deE |
| KarryrControl | Unichain Sepolia | 0xa2AF352587501B866be923cb693aC3938B48b318 |
| KarryrStock (kAAPL) | Unichain Sepolia | 0x51a67C51Be40022A484c9C1DD7EFe2cAa62F5Bb7 |
| KarryrBridge | Unichain Sepolia | 0xCC1bF560103AF20f8bAAdc35945Ac44f02868947 |
| kUSD | Unichain Sepolia | 0x4399daA88e067f68fcb87e968D9F2EF7187BaF9d |
| KarryrPayout | Unichain Sepolia | 0x303f9645B1daCfE3A1Ea29BFbB3997c032759799 |
| KarryrLending | Unichain Sepolia | 0x2858579283fC1B9014A4d794c8719a123326FC60 |
All 22 verified with `cast code` (Register 23,403 B, Watchdog 5,960 B). Wiring read back: Base Control splitTargetCount = 4 (lending, pool, orders, alerts), exDivPool = pool; Unichain Control splitTargetCount = 1 (lending); Register.watchdog = Watchdog.

### Phase 5 v5 — superseded (2026-12-03) — full record in `evidence/deploy-phase5.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrRegister (resend for Watchdog) | Lasna | 0x6D92071a415BCA42433b771D495724880e899815 |
| KarryrWatchdog | Lasna | 0xCE9fCCF3FADB08b0d5D83Cf3AF7c6a71DC52CC78 |
| KarryrIssuer | Base Sepolia | 0x6A74827eAEF1d08b0c9F83375B7c92C0d7D51B7A |
| KarryrMandates | Base Sepolia | 0xe7A77e66e51198b254A5339e2367170CD919E9Cb |
| KarryrUsdRouter (DEMO 1:1) | Base Sepolia | 0x93F7108681d330Afb1C78E85ba4B6BC57e7522Aa |
| KarryrControl | Base Sepolia | 0x706dbE55F358B48Dfad1fdE470b44F96a2C1505b |
| KarryrStock (kAAPL) | Base Sepolia | 0xaDd44518F76a58D84Af9d4811d803b4021715186 |
| KarryrBridge | Base Sepolia | 0xb2A967CFA2d39f9457B9Db590E1843dc5B183b2b |
| kUSD | Base Sepolia | 0x00Cff1038eC1A5BB702dEb622FdFb3ba86B5E91F |
| KarryrPayout | Base Sepolia | 0xaA23dC032d3355f74C84a779Ad4C3867f70F4fD2 |
| KarryrLending | Base Sepolia | 0xfEDBC90a6281Afd3093508Ae21DA56D2Ce138b8D |
| KarryrControl | Unichain Sepolia | 0xFd0e840E5dcA60c54B3815a35c50e40ec3eEE8b9 |
| KarryrStock (kAAPL) | Unichain Sepolia | 0x2a20208a2A60dfD310b2A6A4eA025BA270b071f1 |
| KarryrBridge | Unichain Sepolia | 0x378f01F6a7B02001FCf00308C88B4575C93E343a |
| kUSD | Unichain Sepolia | 0x1c8735Fbe17a731ae0Ed7076e30ab1E88d09E379 |
| KarryrPayout | Unichain Sepolia | 0x9683F7a2671aa27a8391B799183B0D5B3aB92221 |
| KarryrLending | Unichain Sepolia | 0x37c627170ce5e188A2B5f28BF1Bca9927dB7eBd6 |
Verified with `cast code`: Register 18,667 B, Watchdog 5,348 B, others as in v4. `Register.watchdog()` read back = Watchdog. Base Payout deployed with an EMPTY reserve on purpose (RESERVE_BASE=0) for the watchdog gate; topped up during the run.
Lasna facts now VERIFIED live (Phase 5 run): a reactive contract can subscribe to another Lasna contract's events (chainId = Lasna, Watchdog `Tracked` logs); a reactive contract called from another reactive contract's react() can call `requestCallbackV_1_0` and the callback is delivered (Register `Resent` -> Base Funded).

### Phase 4 v4 — superseded (2026-12-03) — full record in `evidence/deploy-phase4.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrRegister (pay-time command, PAY_GAS 9M) | Lasna | 0xff5C507350BC0c4996D4c57219BCEBdc4aeB22C1 |
| KarryrIssuer | Base Sepolia | 0x8C3c08fEa67e2eC7d5De668F1275E4D8ce51c376 |
| KarryrMandates | Base Sepolia | 0xe075A9D741e0452dA07F143AB7AD17314FfBd3A7 |
| KarryrUsdRouter (DEMO 1:1 kUSD->Aave USDC, pre-funded 10,000 USDC) | Base Sepolia | 0x27b00F7Ce79ac571Ec89A30645fdc5C86D0C876D |
| KarryrControl | Base Sepolia | 0xC952613b99E119Eb9C09962B89648f9975A65281 |
| KarryrStock (kAAPL) | Base Sepolia | 0x878451879D6FD5f81CA7af0893AD8d2ADca63068 |
| KarryrBridge | Base Sepolia | 0x3208cf8365e5Aa09CA2Cac39eE0c347b37e56C16 |
| kUSD | Base Sepolia | 0x06795231e245E1e69a4826dCC3De1304809d0B14 |
| KarryrPayout | Base Sepolia | 0x7cF3250963051a26D044a271c97b0aD19576d645 |
| KarryrLending | Base Sepolia | 0x7e6c6cA3CDf8f073ae31904d0d8633446d279C94 |
| KarryrControl | Unichain Sepolia | 0xD833ccbB5af08B70C6c5D2cb9673a3a43B2BF7A4 |
| KarryrStock (kAAPL) | Unichain Sepolia | 0xf79D9ef0E0a481EEC5595f05DDaB7cdB32815a6E |
| KarryrBridge | Unichain Sepolia | 0x348f983383aEfc03316B464E65725F2Abe9Cb1A2 |
| kUSD | Unichain Sepolia | 0x7ADbcdAEb4513921162868F51fACCF19bAAEDbC0 |
| KarryrPayout | Unichain Sepolia | 0xf4955efAfd9962ddd9c32f9F33dB425210985241 |
| KarryrLending | Unichain Sepolia | 0x60B25125Fc489bb5eD2EE85A6D78a875EB6b0697 |
All 16 verified with `cast code` (non-empty; Register 16,627 B). Wiring read back: Payout(Base).mandates = Mandates, Mandates.payout = Payout(Base), router float = 10,000 USDC.

Aave testnet extras (Base Sepolia), verified 2026-12-03:
| Item | Address | Check |
|---|---|---|
| Aave testnet Faucet (owner of test USDC) | 0xD9145b5F45Ad4519c7ACcD6E0A4A82e83bB8A6Dc | code 18,261 B; `isPermissioned()` = false; mint simulated then used |
| variableDebtBasSepUSDC | 0xfb3e85601b7feb3691bbb8779ef0e1069e347204 | `getReserveData(USDC)` word 10; symbol read back |
| Aave test USDT (borrower collateral) | 0x0a215D8ba66387DCA84B284D18c3B4ec3de6E54a | in `getReservesList`; LTV 8050, supply cap 0 (none) |
| Aave test WBTC | 0x54114591963CF60EF3aA63bEfD6eC263D98145a4 | supply reverted `SupplyCapExceeded` (cap full); not used |

### Phase 3 v3 — superseded (2026-12-02) — full record in `evidence/deploy-phase3.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrRegister (17 subs, 20 entries/chain) | Lasna | 0xBa8806299759fA5071c35C30C71fC4c16D1dBB63 |
| KarryrIssuer | Base Sepolia | 0xa2AF352587501B866be923cb693aC3938B48b318 |
| KarryrControl | Base Sepolia | 0xFd0e840E5dcA60c54B3815a35c50e40ec3eEE8b9 |
| KarryrStock (kAAPL) | Base Sepolia | 0x2a20208a2A60dfD310b2A6A4eA025BA270b071f1 |
| KarryrBridge | Base Sepolia | 0x378f01F6a7B02001FCf00308C88B4575C93E343a |
| kUSD | Base Sepolia | 0x1c8735Fbe17a731ae0Ed7076e30ab1E88d09E379 |
| KarryrPayout | Base Sepolia | 0x9683F7a2671aa27a8391B799183B0D5B3aB92221 |
| KarryrLending ($100/share, 1M kUSD liquidity) | Base Sepolia | 0x37c627170ce5e188A2B5f28BF1Bca9927dB7eBd6 |
| KarryrControl | Unichain Sepolia | 0x046c74B3fcfD2734dca9ac0c87bc1f50090A259B |
| KarryrStock (kAAPL) | Unichain Sepolia | 0x2F535fec539E28feAe00c68682eD1479CD44aadA |
| KarryrBridge | Unichain Sepolia | 0xb77726402a3daA01fd683b0336bBC057e88f77bA |
| kUSD | Unichain Sepolia | 0x910b3179C04742261c67c5020726a24a87D004A6 |
| KarryrPayout | Unichain Sepolia | 0x254574B0f9A3771aCedf1Fa35258aAf7093c55B3 |
| KarryrLending ($100/share, 1M kUSD liquidity) | Unichain Sepolia | 0xfDE061dC45aC59ED889188f42ae8b52BdD83c538 |
All 14 verified with `cast code` (non-empty; Register 15,802 B). Both Controls accepted Register callbacks live (fund commands executed, Acks seen), so `_CALLBACK_SENDER` = Register. Register funded via depositTo tx 0x1b5b24e25559d42c39313d3d08d28bfd2fb053b3161f375865bc56c8dcc8af8e.
Unused: one orphaned KarryrControl on Unichain from the first run (nonce-lag failure before Stock).

### Phase 2 v2 — superseded (2026-11-30) — full record in `evidence/deploy-phase2.json`
| Contract | Chain | Address |
|---|---|---|
| KarryrRegister (MINT_GAS 600k) | Lasna | 0x78BE12bFa211bC017FaC12d74642C64Fd01E5A8A |
| KarryrIssuer | Base Sepolia | 0x7ADbcdAEb4513921162868F51fACCF19bAAEDbC0 |
| KarryrControl | Base Sepolia | 0xfDE061dC45aC59ED889188f42ae8b52BdD83c538 |
| KarryrStock (kAAPL) | Base Sepolia | 0x1e6DeCc0399B3D293D17BeF5BF54b22552987A73 |
| KarryrBridge | Base Sepolia | 0x3298A8DD324E9FFe697e0b5E650a56b68960dF57 |
| kUSD | Base Sepolia | 0xF3D5859526139ad60a4B4d8cdAca060dC2E735E4 |
| KarryrPayout | Base Sepolia | 0x3A2C1EE21Cc13011d4F6aaf795Bce6DEB7E1bf54 |
| KarryrControl | Unichain Sepolia | 0xf72112C5A6DE7Ed3ab77159e23f8eA7A7B560316 |
| KarryrStock (kAAPL) | Unichain Sepolia | 0x2ec59794b9a577ee8d561fe1b392A0a4A6b9216b |
| KarryrBridge | Unichain Sepolia | 0x7631cf8c3114fe350b9E3A37A6f5c0c6DC7cB99e |
| kUSD | Unichain Sepolia | 0x37DeA27621f845f4e88807466CB66ad0B881B1bF |
| KarryrPayout | Unichain Sepolia | 0xBFBebdbA9dB34936F177B4e3Da6CE9848E43AFCC |
Note: deployer nonces coincide across chains, so some addresses repeat across chains/versions (e.g. Unichain v2 Stock = Base v1-phase2 Control address). Always read the chain column.

### Superseded
- Phase 2 v1 (`evidence/deploy-phase2-v1.json`): Register 0x9b9FDaAF94733C2B6Ef36d7a8047197b9448Cf2c (MINT_GAS 300k, mint callback OOG). 300 kAAPL permanently in transit there.
- Phase 1 (`evidence/deploy-phase1.json`): Register 0xa1B9129569908BbD7a2894161b087153Fc3f8902.

### Multi-asset
| Contract | Chain | Address |
|---|---|---|
| KarryrAssetRegistry | Base Sepolia | 0x40Cb3e7933623a9c1F8ff47B641470b05f95Cf84 |
| KarryrRegister (kMSFT) | Reactive Lasna | 0xaDd44518F76a58D84Af9d4811d803b4021715186 |
| KarryrIssuer (kMSFT) | Base Sepolia | 0x684a72819a47C549dAF7A19aB70556da5FA9fb0D |
| KarryrRegister (kNVDA) | Reactive Lasna | 0xB2e3988890B992E9fa6A5aA04034A2c868b6D181 |
| KarryrRegister (kTSLA) | Reactive Lasna | 0x7A0640c97Fb9bAB8686ad47220Cbc60360904387 |
| KarryrRegister (kAMZN) | Reactive Lasna | 0xcDacd5D32B0B8e4b59e4331eeA51b321bE3b1D4B |
| KarryrRegister (kGOOG) | Reactive Lasna | 0x175790133756B54EeBa79bD39b8428B19f908AE5 |\n| KarryrWatchdog (kGOOG) | Reactive Lasna | 0xbBFF069ED6cf0717A3BEED1305351755C5a065DC |\n| KarryrGuard (kGOOG) | Reactive Lasna | 0xC6a4Ba3378C0E312713FbD36b6cc316D5DA91599 |\n| KarryrIssuer (kGOOG) | Base Sepolia | 0xa16c947Dc139dcA59d7cD2AF00a00be25198C513 |\n| KarryrPayout (kGOOG) | Base Sepolia | 0x956f58D194906C9c7e0cfAa4d3f61F22b4605085 |\n| KarryrGuardGate (kGOOG) | Base Sepolia | 0x41e7Fa4e57c0306cD5e7A5881579Cf42eF5bA185 |\n| KarryrDrillVault (kGOOG, deliberately vulnerable) | Base Sepolia | 0x818A2262C6e6224462632D0Aac30b4Fc0740Bfa4 |\n| KarryrPayout (kGOOG) | Unichain Sepolia | 0x76c722Aeb9E40ADD997A76B2E671cB340eCBa5cF |\n| KarryrGuardGate (kGOOG) | Unichain Sepolia | 0xa82b80039A2770f7Fff691f157240a02A3D27143 |\nFull stacks: `evidence/deploy-asset-kmsft.json`, `evidence/deploy-asset-knvda.json`, `evidence/deploy-asset-ktsla.json`, `evidence/deploy-asset-kamzn.json`, `evidence/deploy-asset-kgoog.json` (with KARRYR Guard; every kGOOG row above checked with `cast code` on 2026-12-05, all non-empty).
