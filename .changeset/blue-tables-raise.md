---
'openzeppelin-confidential-contracts': minor
---

`VotesConfidential`: `delegateBySig` now takes an explicit `delegator` and a `bytes` signature validated with `SignatureChecker`, adding support for ERC-1271 signatures from smart contract accounts. The `Delegation` EIP-712 type now includes the `delegator` and invalid signatures revert with `VotesInvalidSignature`.
