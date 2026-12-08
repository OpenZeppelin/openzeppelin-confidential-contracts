---
'openzeppelin-confidential-contracts': minor
---

`ERC7984`: Remove the internal `_transferAndCall` function. `confidentialTransferAndCall` and `confidentialTransferFromAndCall` now perform the transfer through `confidentialTransfer` and `confidentialTransferFrom` respectively, then call the receiver, so overrides of these transfer functions also apply to their `AndCall` variants.
