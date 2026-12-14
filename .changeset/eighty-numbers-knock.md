---
'openzeppelin-confidential-contracts': minor
---

`ERC7984ERC20Wrapper`: `_unwrap` checks that `operator` (instead of `msg.sender`) is the holder or one of its operators, and consumes the operator allowance when unwrapping on behalf of a holder.
