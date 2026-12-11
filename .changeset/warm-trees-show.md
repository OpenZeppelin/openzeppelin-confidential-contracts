---
'openzeppelin-confidential-contracts': minor
---

`BatcherConfidential`: `onConfidentialTransferReceived` returns the acceptance selector. Deposits that cannot be joined (the batch's total deposits would overflow) are added to the depositor's `pendingRefund` instead of being sent back, and can be sent to any recipient with `claimRefund`. `onConfidentialTransferReceived` is now `nonReentrant`.
