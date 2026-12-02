---
'openzeppelin-confidential-contracts': minor
---

`IERC7984Receiver`, `ERC7984` and `ERC7984Utils`: `onConfidentialTransferReceived` now returns a `bytes4` that must equal its own selector for the transfer to be accepted, instead of an `ebool`. Transfers to contracts that return any other value (or that don't implement the callback) revert with `ERC7984InvalidReceiver`. `_transferAndCall` no longer refunds the sender, and `ERC7984Utils.checkOnTransferReceived` no longer returns a value. The `ERC7984UtilsUnauthorizedUseOfEncryptedAmount` error was removed.
