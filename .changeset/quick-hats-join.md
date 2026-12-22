---
'openzeppelin-confidential-contracts': minor
---

`BatcherConfidential`: `_join` now returns `(ebool success, euint64 joinedAmount)`. Overrides of `_join` must update their signature.
