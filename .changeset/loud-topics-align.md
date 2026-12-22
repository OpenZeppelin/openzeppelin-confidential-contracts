---
'openzeppelin-confidential-contracts': minor
---

`IERC7984`: Change the `amount` parameter of the `AmountDisclosed` event from `uint64` to `uint256` to match ERC-7984. This changes the event's topic, so indexers must be updated accordingly.
