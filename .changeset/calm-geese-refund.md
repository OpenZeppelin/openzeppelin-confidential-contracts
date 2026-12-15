---
'openzeppelin-confidential-contracts': minor
---

`BatcherConfidential`: `onConfidentialTransferReceived` returns the acceptance selector and sends any amount that could not be joined back to the sender with an explicit transfer, since the token no longer refunds.
