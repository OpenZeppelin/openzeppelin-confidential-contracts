---
'openzeppelin-confidential-contracts': minor
---

`ERC7984Omnibus`: Add an `operator` argument to `_confidentialTransferFromOmnibus` and call `_transfer` instead of `confidentialTransferFrom`. Caller ACL access to `amount` is no longer checked in `_confidentialTransferFromOmnibus`.
