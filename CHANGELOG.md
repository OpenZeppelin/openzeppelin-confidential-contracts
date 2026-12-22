# openzeppelin-confidential-contracts


## 0.6.0-rc.0 (2026-12-22)

- `VotesConfidential`: `delegateBySig` now takes an explicit `delegator` and a `bytes` signature validated with `SignatureChecker`, adding support for ERC-1271 signatures from smart contract accounts. The `Delegation` EIP-712 type now includes the `delegator` and invalid signatures revert with `VotesInvalidSignature`. ([#491](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/491))
- `ERC7984ERC20Wrapper`: Make ERC-1363 wrap recipient decoding strict (empty or exactly 20 packed bytes) and add an overridable internal function `_getOnTransferReceivedWrapRecipient`. ([#437](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/437))
- `IERC7984Receiver`, `ERC7984` and `ERC7984Utils`: `onConfidentialTransferReceived` now returns a `bytes4` that must equal its own selector for the transfer to be accepted, instead of an `ebool`. Transfers to contracts that return any other value (or that don't implement the callback) revert, so receivers written for the previous `ebool` interface no longer accept transfers. `confidentialTransferAndCall` and `confidentialTransferFromAndCall` no longer refund the sender: they return the full amount transferred to the receiver, and any amount the receiver sends back is a separate transfer. `ERC7984Utils.checkOnTransferReceived` no longer returns a value. The `ERC7984UtilsUnauthorizedUseOfEncryptedAmount` error was removed. ([#492](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/492))
- `BatcherConfidential`: Bubble up the `finalizeUnwrap` revert in `dispatchBatchCallback` unless the batch's unwrap request is no longer pending, so that a batch cannot proceed without having received its underlying tokens. ([#457](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/457))
- `IERC7984` and `ERC7984`: Add a `bytes32 indexed memo` field to the `ConfidentialTransfer` event (`amount` is no longer indexed), and add overloads of `confidentialTransfer`, `confidentialTransferFrom`, `confidentialTransferAndCall` and `confidentialTransferFromAndCall` that take a trailing `bytes32 memo` argument. The internal `_mint`, `_burn`, `_transfer` and `_update` functions take an additional `bytes32 memo` parameter. Public confidential transfer functions without input proofs have been removed. ([#367](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/367))
- `HandleHelper`: Add a library with `toExternal` functions that convert `euint64` and `eaddress` handles to `externalEuint64` and `externalEaddress`, for passing existing handles to functions that take external encrypted inputs with an empty input proof. ([#367](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/367))
- `ERC7984ERC20Wrapper`: `_unwrap` checks that `operator` (instead of `msg.sender`) is the holder or one of its operators, and consumes the operator allowance when unwrapping on behalf of a holder. ([#445](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/445))
- `ERC7984BalanceCapHookModule` and `ERC7984HolderCapHookModule`: Switch module manager authentication from agent check to calling `IERC7984Hooked-isModuleManager` on the token. ([#407](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/407))
- `ERC7984ERC20Wrapper`: Allow developers to associate 12 bytes of metadata with an unwrap request. This gets packed into the storage slot that is already being used to store the unwrap request recipient. Note that the internal `_unwrap` function signature changed to accept an additional `bytes12 unwrapMetadata` parameter, so contracts overriding `_unwrap` must update their signature accordingly. ([#412](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/412))
- `ERC7984Omnibus`: Remove `confidentialTransferAndCallOmnibus`, `confidentialTransferFromAndCallOmnibus` and `_confidentialTransferFromAndCallOmnibus`. Omnibus transfers no longer support receiver callbacks. ([#497](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/497))
- `ERC7984`: `_update` gives `operator` a transient FHE allowance for the transferred amount when it differs from `from`. This replaces the allowance previously granted to `msg.sender` in `confidentialTransferFrom` and `_transferAndCall`. ([#492](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/492))
- `IERC7984` and `ERC7984`: remove the `contractURI` function ([#310](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/310))
- `IERC7984Rwa` and `ERC7984Rwa`: These contracts were removed. They will live in a Tokeny repo going forward. ([#402](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/402))
- `ERC7984Hooked`: Add the `IERC7984Hooked` interface to supported interface for ERC-165. ([#407](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/407))
- `IERC7984`: Change the `amount` parameter of the `AmountDisclosed` event from `uint64` to `uint256` to match ERC-7984. This changes the event's topic, so indexers must be updated accordingly. ([#507](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/507))
- `ERC7984ERC20Wrapper`: Remove the `unwrap` function that takes an existing `euint64` handle. Existing handles can be passed to the remaining `unwrap` function with an empty input proof. ([#487](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/487))
- `ERC7984`: Add encrypted spending limits to operators. `setOperator` now takes an encrypted `limit` and its input proof, `isOperator` returns the remaining allowance alongside the approval status, and `OperatorSet` emits the limit. A `limit` handle of `~bytes32(0)` registers an unlimited operator. The internal `_setOperator` takes the limit, and `_update` now checks that `operator` is an operator of `from` and consumes its allowance when moving or burning tokens on behalf of a holder. ([#445](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/445))
- `ERC7984ContractURI`: add an extension of {ERC7984} that adds the `contractURI()` function--allowing for additional metadata to be associated with the token. ([#310](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/310))
- `ERC7984`: `confidentialTransfer`, `confidentialTransferFrom`, `confidentialTransferAndCall` and `confidentialTransferFromAndCall` are no longer virtual and now call their overload with a trailing `bytes32 memo` argument, passing an empty memo. Override the memo overloads to customize their behavior. ([#367](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/367))
- `ERC7984ERC20Wrapper` and `IERC7984ERC20Wrapper`: Emit the `Wrap` event when wrapping tokens. ([#410](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/410))
- `BatcherConfidential`: `_join` now returns `(ebool success, euint64 joinedAmount)`. Overrides of `_join` must update their signature. ([#473](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/473))
- `ERC7984`, `ERC7984ERC20Wrapper`, `ERC7984Freezable`, `ERC7984Hooked`, `ERC7984ObserverAccess`, `ERC7984Restricted`, `ERC7984Votes`: Add an `operator` argument to `_update`, `_mint`, `_burn`, `_transfer`, `_wrap` and `_unwrap`. Public functions pass `msg.sender` and `ERC7984ERC20Wrapper.onTransferReceived` passes the ERC-1363 `operator`. ([#483](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/483))
- `ERC7984`: Remove the internal `_transferAndCall` function. `confidentialTransferAndCall` and `confidentialTransferFromAndCall` now perform the transfer through `confidentialTransfer` and `confidentialTransferFrom` respectively, then call the receiver, so overrides of these transfer functions also apply to their `AndCall` variants. ([#445](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/445))
- `ERC7984Hooked`, `IERC7984HookModule`, `ERC7984HookModule`, `ERC7984BalanceCapHookModule`, `ERC7984HolderCapHookModule`: Pass the initiating operator to `preTransfer` and `postTransfer` hook modules. ([#450](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/450))
- `BatcherConfidential`: Add the internal `_validateExchangeRate` hook, which `dispatchBatchCallback` calls to accept or reject a batch's exchange rate. It accepts any rate by default (`dispatchBatchCallback` always rejects `0`). ([#471](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/471))
- `BatcherConfidential`: replace `quit(uint256)` with `quit(uint256,address)` so callers can choose the refund recipient, update `_quit` accordingly, and include the recipient in `Quit` events. ([#403](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/403))
- `ERC7984Omnibus`: Remove the omnibus transfer functions that take existing `eaddress` and `euint64` handles. Existing handles can be passed to the remaining functions with an empty input proof. ([#481](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/481))
- `ERC7984`: Revert in `_setOperator` when the holder or `address(0)` is set as the operator. ([#446](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/446))
- `ERC7984ERC20Wrapper`: Amounts that were paid for but not minted when `_mint` fails are credited to the sender of the underlying as a pending refund, which can be read with the new `pendingRefund` getter and redeemed for the underlying with `claimRefund`. `_wrap` now takes the `from` address that sent the underlying. ([#413](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/413))
- `Auditor`: Add an abstract contract with internal `_addAuditor` and `_removeAuditor` functions that grant and revoke wildcard user decryption delegation, allowing an auditor to decrypt all handles the inheriting contract can decrypt (without being able to operate on them). ([#420](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/420))
- `BatcherConfidential`: `onConfidentialTransferReceived` returns the acceptance selector. Deposits that cannot be joined (the batch's total deposits would overflow) are added to the depositor's `pendingRefund` instead of being sent back, and can be sent to any recipient with `claimRefund`. `onConfidentialTransferReceived` is now `nonReentrant`. ([#495](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/495))
- `IERC7984Hooked`: Add an interface for `ERC7984Hooked`, which is a token extension that support hook modules. ([#407](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/407))

## 0.5.3 (2026-08-10)

- `BatcherConfidential`: Extract logic from `quit` into internal function `_quit`. Developers can now call `_quit(batchId, address)` from a derived contract to quit on behalf of a depositor. ([#435](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/435))

## 0.5.2 (2026-08-04)

- `VestingWalletConfidential`: Ensure that tokens are allowed to access handles they return (or the handle is uninitialized). ([#423](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/423))
- `ERC7984`: Check that `IERC7984Receiver` has ACL access to the ebool they return (or the handle is uninitialized). ([#428](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/428))

## 0.5.1 (2026-06-22)

- `BatcherConfidential`: Initialize the zero value before unwrapping when dispatching a batch with no contributions.

## 0.5.0 (2026-06-17)

### Token

- `ERC7984`: Remove revert on transfer where the sender has an uninitialized balance. ([#357](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/357))
- `ERC7984Hooked`: Add an `ERC7984` extension that calls external hooks before and after transfer of confidential tokens. ([#332](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/332))
- `ERC7984HookModule`: Add a base hook module for building modules compatible with `ERC7984Hooked`. ([#351](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/351))
- `ERC7984BalanceCapHookModule`: Add an example hook module that enforces a confidential balance cap for the token. ([#351](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/351))
- `ERC7984HolderCapHookModule`: Add an example hook module that enforces a maximum number of holders for the token. ([#351](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/351))
- `ERC7984Rwa`: Always call `_update` on transfers (even force). Bypass restriction via restriction override. ([#339](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/339))
- `ERC7984Rwa`: Add token recovery functionality. ([#341](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/341))
- `ERC7984Rwa`: Bypass recipient on RWA force transfer in addition to sender. ([#372](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/372))
- `ERC7984Rwa`: Block overrides of `Context` functions (`_msgSender()`, `_msgData()`). ([#382](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/382))
- `IERC7984Rwa`: Add token recovery function and event. ([#341](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/341))

### Finance

- `BatcherConfidential`: Revert if underlying `toToken` balance changes during a partial route execution. ([#385](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/385))

### Utils

- `FHESafeMath`: Add `saturatingAdd` and `saturatingSub` functions. ([#341](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/341))
- `HandleAccessManager`: Return false by default in `_validateHandleAllowance`. ([#338](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/338))

## 0.4.1 (2026-06-08)

### Bug Fixes

- `BatcherConfidential`: Enable decryption of the `joinedAmount` in `BatcherConfidential`. ([#387](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/387))

## 0.4.0 (2026-03-20)

- Migrate `@fhevm/solidity` dependency to `0.11.1` ([#311](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/311))
- Upgrade openzeppelin/contracts and openzeppelin/contracts-upgradeable to v5.6.1 ([#314](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/314))

### Token

- `ERC7984ERC20Wrapper`: use a bytes32 unwrap request identifier instead of identifying batches by the euint64 unwrap amount. ([#326](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/326))
- `ERC7984ERC20Wrapper`: Support ERC-165 interface detection on `ERC7984ERC20Wrapper`. ([#267](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/267))
- `ERC7984ERC20Wrapper`: return the amount of wrapped token sent on wrap calls. ([#307](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/307))
- `ERC7984ERC20Wrapper`: return unwrapped amount on `unwrap` calls ([#288](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/288))
- `ERC7984ERC20Wrapper`: revert on wrap if there is a chance of total supply overflow. ([#268](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/268))
- `ERC7984Restricted`, `ERC7984Rwa`: Rename `isUserAllowed` to `canTransact` ([#291](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/291))

### Finance

- `BatcherConfidential`: A batching primitive that enables routing between two `ERC7984ERC20Wrapper` contracts via a non-confidential route. ([#293](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/293))

### Utils

- `HandleAccessManager`: change `_validateHandleAllowance` to return a boolean and validate it. ([#303](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/303))

## 0.3.1 (2026-01-06)

### Bug fixes

- `ERC7984ERC20Wrapper`: revert on wrap if there is a chance of total supply overflow. ([#268](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/268))

## 0.3.0 (2025-11-28)

- Migrate `@fhevm/solidity` from v0.7.0 to 0.9.1 ([#202](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/202), [#248](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/248), [#254](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/254))

### Token

- Rename all `ConfidentialFungibleToken` files and contracts to use `ERC7984` instead. ([#158](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/158))
- `ERC7984`: Change `tokenURI()` to `contractURI()` following change in the ERC. ([#209](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/209))
- `ERC7984`: Support ERC-165 interface detection on ERC-7984. ([#246](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/246))
- `IERC7984`: Change `tokenURI()` to `contractURI()` following change in the ERC. ([#209](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/209))
- `IERC7984`: Support ERC-165 interface detection on ERC-7984. ([#246](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/246))
- `ERC7984Omnibus`: Add an extension of `ERC7984` that exposes new functions for transferring between confidential subaccounts on omnibus wallets. ([#186](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/186))
- `ERC7984ObserverAccess`: Add an extension for ERC7984, which allows each account to add an observer who is given access to their transfer and balance amounts. ([#148](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/148))
- `ERC7984Restricted`: An extension of `ERC7984` that implements user account transfer restrictions. ([#182](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/182))
- `ERC7984Freezable`: Add an extension to `ERC7984` that implements internal functions with the ability to freeze/unfreeze user tokens. ([#151](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/151))
- `ERC7984Rwa`: An extension of `ERC7984`, that supports confidential Real World Assets (RWAs). ([#160](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/160))

### Utils

- `FHESafeMath`: Add `tryAdd` and `trySub` functions that return 0 upon failure. ([#206](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/206))
- `FHESafeMath`: Support non-initialized inputs in `tryIncrease(..)`/`tryDecrease(..)`. ([#183](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/183))

## 0.2.0 (2025-08-14)

- Upgrade all contracts to use `@fhevm/solidity` 0.7.0. ([#27](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/27))

### Token

- `IConfidentialFungibleToken`: Prefix `totalSupply` and `balanceOf` functions with confidential. ([#93](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/93))
- `IConfidentialFungibleToken`: Rename `EncryptedAmountDisclosed` event to `AmountDisclosed`. ([#93](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/93))
- `ConfidentialFungibleToken`: Change the default decimals from 9 to 6. ([#74](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/74))
- `ConfidentialFungibleTokenERC20Wrapper`: Add an internal function to allow overriding the max decimals used for wrapped tokens. ([#89](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/89))
- `ConfidentialFungibleTokenERC20Wrapper`: Add an internal function to allow overriding the underlying decimals fallback value. ([#133](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/133))

### Governance

- `VotesConfidential`: Add votes governance utility for keeping track of FHE vote delegations. ([#40](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/40))
- `ConfidentialFungibleTokenVotes`: Add an extension of `ConfidentialFungibleToken` that implements `VotesConfidential`. ([#40](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/40))

### Finance

- `VestingWalletConfidential`: A vesting wallet that releases confidential tokens owned by it according to a defined vesting schedule. ([#91](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/91))
- `VestingWalletCliffConfidential`: A variant of `VestingWalletConfidential` which adds a cliff period to the vesting schedule. ([#91](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/91))
- `VestingWalletConfidentialFactory`: A generalized factory that allows for batch funding of confidential vesting wallets. ([#102](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/102))

### Misc

- `HandleAccessManager`: Minimal contract that adds a function to give allowance to callers for a given ciphertext handle. ([#143](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/143))
- `ERC7821WithExecutor`: Add an abstract contract that inherits from `ERC7821` and adds an `executor` role. ([#102](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/102))
- `CheckpointsConfidential`: Add a library for handling checkpoints with confidential value types. ([#60](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/60))
- `TFHESafeMath`: Renamed to `FHESafeMath`. ([#137](https://github.com/OpenZeppelin/openzeppelin-confidential-contracts/pull/137))
