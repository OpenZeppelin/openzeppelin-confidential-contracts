---
'openzeppelin-confidential-contracts': minor
---

`ERC7984ERC20Wrapper`: Amounts that were paid for but not minted when `_mint` fails are credited to the sender of the underlying as a pending refund, which can be read with the new `pendingRefund` getter and redeemed for the underlying with `claimRefund`. `_wrap` now takes the `from` address that sent the underlying.
