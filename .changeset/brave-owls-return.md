---
'openzeppelin-confidential-contracts': minor
---

`IERC7984Receiver`, `ERC7984` and `ERC7984Utils`: `onConfidentialTransferReceived` now returns a `bytes4` that must equal its own selector for the transfer to be accepted, instead of an `ebool`. Transfers to contracts that return any other value (or that don't implement the callback) revert, so receivers written for the previous `ebool` interface no longer accept transfers. `_transferAndCall` no longer refunds the sender: `confidentialTransferAndCall` and `confidentialTransferFromAndCall` return the full amount transferred to the receiver, and any amount the receiver sends back is a separate transfer. `ERC7984Utils.checkOnTransferReceived` no longer returns a value. The `ERC7984UtilsUnauthorizedUseOfEncryptedAmount` error was removed.
