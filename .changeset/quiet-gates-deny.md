---
'openzeppelin-confidential-contracts': minor
---

`ERC7984`, `ERC7984Omnibus`, `ERC7984ObserverAccess`, `HandleAccessManager`: Prevent ACL-denied accounts from granting handle access via these contracts. `setOperator`, `requestDiscloseEncryptedAmount`, `confidentialTransferFromOmnibus`, `setObserver` and `getHandleAllowance` now revert for accounts on the ACL deny list.
