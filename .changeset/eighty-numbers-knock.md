---
'openzeppelin-confidential-contracts': minor
---

`ERC7984ERC20Wrapper`: `_unwrap` now checks that the caller is the holder or one of its operators, which callers previously had to do, and consumes the operator allowance when unwrapping on behalf of a holder.
