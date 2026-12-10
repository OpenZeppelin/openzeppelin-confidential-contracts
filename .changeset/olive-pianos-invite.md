---
'openzeppelin-confidential-contracts': minor
---

`ERC7984`: Add encrypted spending limits to operators. `setOperator` now takes an encrypted `limit` and its input proof, `isOperator` returns the remaining allowance alongside the approval status, and `OperatorSet` emits the limit, which changes the `IERC7984` interface id. Operator-initiated transfers decrement the allowance by the amount actually moved, while a transfer that exceeds the remaining allowance moves nothing. A `limit` handle of `~bytes32(0)` registers an unlimited operator. The internal `_setOperator` takes the limit, and the new internal `_spendAsOperator` checks the operator and consumes its allowance when moving or burning tokens on behalf of a holder. `ERC7984ERC20Wrapper`: `_unwrap` now checks that the caller is the holder or one of its operators, which callers previously had to do, and consumes the operator allowance when unwrapping on behalf of a holder.
