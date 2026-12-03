# Out-of-scope ideas
_None yet._

- **Netting with a mint/burn cash token:** KarryrCashNet (built 2026-12-04) is lock-and-release against floats because kUSD v8 has a fixed minter and no burn; a kUSD with a bridge minter would let the net amount actually cross chains and let the Payouts fund through CashNet instead of local reserves.
- **Rate agent:** date observations precisely (read Aave lastUpdateTimestamp on the destination) and add deposit monitoring / auto top-up alerts for reactive contracts. (2026-12-04)
