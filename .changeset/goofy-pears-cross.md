---
'openzeppelin-confidential-contracts': minor
---

`ERC7984`: `_update` gives `operator` a transient FHE allowance for the transferred amount when it differs from `from`. This replaces the allowance previously granted to `msg.sender` in `confidentialTransferFrom` and `_transferAndCall`, and now also applies to mints, burns, wraps and unwraps.
