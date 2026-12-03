# Aborted / compromised runs

- `latency-bridge-1796339957.json` (2026-12-04): the v8 Register ran out of lREACT (debt 0.0206) during the 20 transfers; Reactive stopped delivering to it until the debt was paid (depositTo 0.08 lREACT, tx 0x2b39f77dbf8e69b914d934f7f46bf717dde4baf8f7dc126437a98d44e7a0ba23). Only 6 of 20 completed before the deadline and their latencies include the outage. Not used in JUDGE.md. Clean signals: Lasna -> Unichain callback 3-4 s; Base -> Lasna reaction about -0.5 s (clock offset between chains).
