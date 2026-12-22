---
'openzeppelin-confidential-contracts': minor
---

`BatcherConfidential`: `dispatchBatch` is now `nonReentrant`, so it can no longer be called while another `nonReentrant` function of the batcher is executing (such as from a `fromToken` transfer hook during `quit`).
