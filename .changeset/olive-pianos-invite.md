---
'openzeppelin-confidential-contracts': minor
---

`ERC7984`: Add encrypted spending limits to operators. `setOperator` now takes an encrypted `limit` and its input proof, `isOperator` returns the remaining allowance alongside the approval status, and `OperatorSet` emits the limit, which changes the `IERC7984` interface id. A `limit` handle of `~bytes32(0)` registers an unlimited operator. The internal `_setOperator` takes the limit, and `_update` now checks that `operator` is an operator of `from` and consumes its allowance when moving or burning tokens on behalf of a holder.

`ERC7984ERC20Wrapper`: `_unwrap` now checks that the caller is the holder or one of its operators, which callers previously had to do, and consumes the operator allowance when unwrapping on behalf of a holder.
