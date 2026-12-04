# Out-of-scope ideas
_None yet._

- **Netting with a mint/burn cash token:** KarryrCashNet (built 2026-12-04) is lock-and-release against floats because kUSD v8 has a fixed minter and no burn; a kUSD with a bridge minter would let the net amount actually cross chains and let the Payouts fund through CashNet instead of local reserves.
- **Rate agent:** date observations precisely (read Aave lastUpdateTimestamp on the destination) and add deposit monitoring / auto top-up alerts for reactive contracts. (2026-12-04)

- **Replay missed origin events (BUILT 2026-12-04, see BUILD_LOG; remaining idea: have the Watchdog trigger it automatically):** Reactive drops events while a reactive contract is in debt (observed 2026-12-04). Add `replayBurn(transferId)` / `replayMint(transferId)` on KarryrBridge that re-emit stored records, have the Register accept them idempotently by transferId, and let the Watchdog request replays when chain supply and the mirror disagree. Also: an on-chain low-balance alarm for reactive contracts.
