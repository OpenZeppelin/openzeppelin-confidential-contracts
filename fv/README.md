# Running formal verification tool

These instructions detail the process for running the Certora Prover on OpenZeppelin Confidential Contracts, and
summarize what the specs verify.

The specs cover `ERC7984ERC20Wrapper`
([contracts/token/ERC7984/extensions/ERC7984ERC20Wrapper.sol](../contracts/token/ERC7984/extensions/ERC7984ERC20Wrapper.sol))
and the `ERC7984` confidential token it extends, at `master` d9927be (2026-11-25). Further specs check the
model of the FHEVM host contracts that the wrapper specs use.

Documentation for the Certora Prover and the specification language is available [here](https://docs.certora.com).

## Prerequisites

Follow the [Certora installation guide](https://docs.certora.com/en/latest/docs/user-guide/getting-started/install.html)
in order to get the Certora Prover Package and the `solc` executable folder in your path. The configurations use
solc 0.8.27 under the name `solc8.27`.

The configurations also read dependencies from `node_modules` and from the `lib/openzeppelin-contracts` submodule.
Install them from the root of the repository:

```bash
npm ci
git submodule update --init lib/openzeppelin-contracts
```

> **Note**
> An API Key is required to run the prover (`CERTORAKEY`). The prover is not run in CI.

## Running the verification

The specs of the wrapper are in `fv/specs/ERC7984ERC20Wrapper/`. The specs in `fv/specs/FHEVMHost/` check the
wrapper specs' model of the FHEVM ACL and executor against the real host contracts. Each spec is run by a `.conf` file
in `fv/confs/` that holds its pre-configured options:

| Configuration | Spec | What it verifies |
|---|---|---|
| `wrapper_solvency` | `solvency.spec` | Backing and supply |
| `wrapper_wrap` | `wrap.spec` | Wrapping, directly and through the ERC-1363 callback |
| `wrapper_unwrap` | `unwrap.spec` | Unwrap requests and their finalization |
| `wrapper_transfer` | `transfer.spec` | Confidential transfers and operators |
| `wrapper_callback` | `callback.spec` | Transfer-and-call and refunds |
| `wrapper_acl` | `acl.spec` | ACL permissions on encrypted handles |
| `wrapper_params` | `params.spec` | Decimals, rate, underlying and ERC-165 |
| `probe_constructor` | `probe_constructor.spec` | Probes of the constructor (not properties) |
| `host_acl` | `FHEVMHost/acl.spec` | The ACL model, against the FHEVM host ACL |
| `host_executor` | `FHEVMHost/executor.spec` | The FHE-operation model, against the FHEVM host executor |

The specs share their models through `fv/specs/ERC7984ERC20Wrapper/setup/`: FHE and ACL (`fhe.spec`), the underlying
token (`underlying.spec`), balance and supply ghosts (`ledger.spec`), a dispatcher over every transfer entry point
(`transfers.spec`) and the invariants that other rules rely on (`invariants.spec`).

Run a configuration from the root of the repository with:

```bash
certoraRun fv/confs/NAME.conf [--rule RULE_NAME]
```

Example usage:

```bash
certoraRun fv/confs/wrapper_solvency.conf # Run every rule of the solvency spec
certoraRun fv/confs/wrapper_unwrap.conf --rule finalizePaysRecordedReceiverOnce # Run a single rule
```

> **Note**
> `advertisesTokenWrapperAndReceiverInterfaces` must be run with `--rule_sanity none`. `supportsInterface` reads no
> state, so the sanity check for a trivial postcondition fails by construction.

The slowest rules take about 7 to 8 minutes each.

## Adapting to changes in the contracts

The contracts are verified unmodified: no patches are applied. The rules run on harness contracts found in the
`fv/harnesses` directory:

- `ERC7984ERC20WrapperHarness.sol` is the smallest deployable `ERC7984ERC20Wrapper`: the wrapper with the same FHEVM
  configuration as the mock in `contracts/mocks`, and empty name, symbol and contract URI. The mock itself is not used,
  because its `$_mint` and `$_burn` would let any caller change the supply.
- `WrapperSpecHelper.sol` computes pure values that CVL cannot, such as interface ids and the ERC-1363 data that names a
  recipient.
- `UnderlyingDecimalsMock.sol` is a token with a configurable `decimals()`, used by the probes.
- `host/ACLHarness.sol` and `host/FHEVMExecutorHarness.sol` are the FHEVM host ACL and executor from
  `node_modules/@fhevm/host-contracts-cleartext` (version 0.13.0-1), with views of the ACL's transient permission list
  and of a handle's type byte.
- `host/fhevm-config/addresses.sol` replaces the deployment-generated address file that the host contracts import, with
  the addresses of the local deployment.

The specs name the wrapper's storage fields and entry points. If those change, update
`setup/ledger.spec` (storage hooks) and `setup/transfers.spec` (transfer entry points) first, and update the code
version at the top of this file. If the `@fhevm` dependencies change, rerun `host_acl` and `host_executor`.

## Results

Results as of 2026-11-30. Each result links to the prover report of the rule's best run.

| | Count |
|---|---|
| Rules and invariants | 63, in 7 configurations |
| Verified | 61, including 3 `satisfy` witnesses that found the scenario |
| Violated | 2, both open questions (see below) |
| Probes (expected VIOLATED, not properties) | 2 |
| Checks of the FHE model against the host contracts | 18, in 2 configurations: 17 verified, 1 violated as expected ([below](#checks-of-the-fhe-model-against-the-host-contracts)) |

Every result holds under the assumptions in [ASSUMPTIONS.md](ASSUMPTIONS.md), summarized [below](#assumptions).

- **The wrapper is solvent.** The underlying it holds always covers, at the fixed rate, every confidential token in
  circulation plus every unwrap request not yet finalized. The total supply always equals the sum of balances. This
  holds for an underlying token that behaves as a standard ERC-20 and pays before an ERC-1363 callback
  ([below](#soundness-of-the-models)).
- **Wrap and unwrap move exactly the right amounts.** A wrap takes `x - x mod rate` and credits `floor(x / rate)`. A
  finalization pays `decrypted_amount * rate` once, to the receiver recorded at request time, and only with an
  accepted KMS proof.
- **Transfers conserve value and do not leak information.** A transfer moves the full amount or nothing. It never
  touches an uninvolved balance and never mints or burns. Whether it reverts depends only on public conditions, not on
  encrypted balances or amounts, up to the reverts the FHE model drops ([below](#soundness-of-the-models)).
- **Permissions on encrypted handles stay correct.** A transfer gives no third party access to either party's
  balance. Stored balance handles stay usable by the wrapper and their holder. Moving or disclosing an existing
  encrypted amount needs the caller's permission.

### Open questions

Each violated rule states one reading of the intended behaviour. The code does not follow that reading, and it is for
OpenZeppelin to say which reading is intended.

#### 1. A transient permission is enough to make an amount publicly decryptable

Rule `transientAllowanceCannotBeEscalatedToPublicDisclosure` (`acl.spec`) is
[VIOLATED](https://prover.certora.com/output/6893/56862ffe3ede4e74ab3fe74f2c46a9d0?anonymousKey=e3313e8688f5576364207123adad93ac5347b093).

`confidentialTransferFrom` gives the calling operator a transient permission on the amount it returns.
`requestDiscloseEncryptedAmount` accepts any `FHE.isAllowed` permission, transient ones included. So in the same
transaction an operator can make the transferred amount publicly decryptable, and that cannot be undone. The rule
requires a persistent permission for disclosure.

**Question:** should a transient permission be enough to request public disclosure?

#### 2. Confidential tokens sent to the wrapper's own address are stranded

Rule `transferToTokenContractStrandsCollateral` (`callback.spec`) is
[VIOLATED](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade).

A confidential transfer to `address(this)` succeeds. The wrapper has no way to move its own confidential balance, so
those tokens can never be transferred or unwrapped again, and the underlying that backs them stays locked in the
wrapper.

**Question:** should transfers to the wrapper's own address be rejected?

### Backing and supply (`wrapper_solvency`)

The first five rows are invariants. Other rules rely on them through `requireBooksInvariants()`.

| Rule | Property | Result |
|---|---|---|
| totalSupplyIsSumOfBalances | The confidential total supply equals the sum of all balances. | [Verified](https://prover.certora.com/output/6893/c6a2565baca243ebbfc1a6e4b1c48b67?anonymousKey=a8e4827b6e2dba549316c93c7bd60e6f714f1781) |
| zeroAddressHoldsNothing | The zero address never holds a balance. | [Verified](https://prover.certora.com/output/6893/c6a2565baca243ebbfc1a6e4b1c48b67?anonymousKey=a8e4827b6e2dba549316c93c7bd60e6f714f1781) |
| rateIsPositive | The rate is positive. | [Verified](https://prover.certora.com/output/6893/c6a2565baca243ebbfc1a6e4b1c48b67?anonymousKey=a8e4827b6e2dba549316c93c7bd60e6f714f1781) |
| pendingSumIsNonNegative | The amount held by pending unwrap requests is never negative. | [Verified](https://prover.certora.com/output/6893/c6a2565baca243ebbfc1a6e4b1c48b67?anonymousKey=a8e4827b6e2dba549316c93c7bd60e6f714f1781) |
| wrapperIsSolvent | Underlying held ≥ rate × (supply + pending unwrap amounts). | [Verified](https://prover.certora.com/output/6893/ade22a8dd690414ca376ddbddfec4994?anonymousKey=8faf7dc314e319461894f1fd3275f8a2c75248f1) |
| surplusUnchangedByWrapperOperations | Every operation except the callback wrap leaves the surplus `held - rate * (supply + pending)` unchanged. | [Verified](https://prover.certora.com/output/6893/ade22a8dd690414ca376ddbddfec4994?anonymousKey=8faf7dc314e319461894f1fd3275f8a2c75248f1) |
| callbackWrapConsumesDeliveredAmount | A callback wrap consumes exactly the amount the token delivered. | [Verified](https://prover.certora.com/output/6893/ade22a8dd690414ca376ddbddfec4994?anonymousKey=8faf7dc314e319461894f1fd3275f8a2c75248f1) |
| directTransfersDoNotAffectBooks | Underlying sent directly to the wrapper changes no balance, supply or request. | [Verified](https://prover.certora.com/output/6893/ade22a8dd690414ca376ddbddfec4994?anonymousKey=8faf7dc314e319461894f1fd3275f8a2c75248f1) |
| inferredTotalSupplyIsAtLeastSupply | The public estimate `underlying_held / rate` is at least the actual supply. | [Verified](https://prover.certora.com/output/6893/ade22a8dd690414ca376ddbddfec4994?anonymousKey=8faf7dc314e319461894f1fd3275f8a2c75248f1) |
| supplyMovesOnlyByWrapAndUnwrapRequest | Supply rises only by wrapping and falls only by unwrap requests. | [Verified](https://prover.certora.com/output/6893/ade22a8dd690414ca376ddbddfec4994?anonymousKey=8faf7dc314e319461894f1fd3275f8a2c75248f1) |
| underlyingLeavesOnlyByFinalizeOrRefund | Underlying leaves only by finalization or the callback-wrap remainder refund, at most once per call. | [Verified](https://prover.certora.com/output/6893/ade22a8dd690414ca376ddbddfec4994?anonymousKey=8faf7dc314e319461894f1fd3275f8a2c75248f1) |
| wrapperNeverGrantsAllowance | The wrapper never approves anyone on its underlying. | [Verified](https://prover.certora.com/output/6893/c6a2565baca243ebbfc1a6e4b1c48b67?anonymousKey=a8e4827b6e2dba549316c93c7bd60e6f714f1781) |

### Wrapping (`wrapper_wrap`)

| Rule | Property | Result |
|---|---|---|
| wrapTakesRoundedAmountAndCreditsQuotient | Wrapping `x` takes `x - x mod rate`, credits `floor(x / rate)` and changes no other balance. | [Verified](https://prover.certora.com/output/6893/6ea2ed9f6a8e46d99b7ba49ff4b47747?anonymousKey=5a317c765ea6e7a5672de14d8dd3ca1e8ab6e225) |
| wrapToZeroAddressReverts | A wrap to the zero address reverts. | [Verified](https://prover.certora.com/output/6893/cae6e72efefc4b6e899ffde95d795de7?anonymousKey=f21ae5d30fc7a9f369ceaaaafed2b6096f706f65) |
| wrapRespectsSupplyCap | A wrap never pushes `underlying_held / rate` above the uint64 maximum. | [Verified](https://prover.certora.com/output/6893/cae6e72efefc4b6e899ffde95d795de7?anonymousKey=f21ae5d30fc7a9f369ceaaaafed2b6096f706f65) |
| callbackWrapOnlyFromUnderlying | Only the underlying token can trigger `onTransferReceived`. | [Verified](https://prover.certora.com/output/6893/cae6e72efefc4b6e899ffde95d795de7?anonymousKey=f21ae5d30fc7a9f369ceaaaafed2b6096f706f65) |
| callbackWrapWithEmptyDataCreditsSender | With empty data, the sender is credited and gets the remainder back. | [Verified](https://prover.certora.com/output/6893/6ea2ed9f6a8e46d99b7ba49ff4b47747?anonymousKey=5a317c765ea6e7a5672de14d8dd3ca1e8ab6e225) |
| callbackWrapWithAddressDataCreditsThatAddress | With 20-byte data, that address is credited and the sender gets the remainder. | [Verified](https://prover.certora.com/output/6893/6ea2ed9f6a8e46d99b7ba49ff4b47747?anonymousKey=5a317c765ea6e7a5672de14d8dd3ca1e8ab6e225) |
| callbackWrapWithOtherDataReverts | Data of any other length reverts. | [Verified](https://prover.certora.com/output/6893/cae6e72efefc4b6e899ffde95d795de7?anonymousKey=f21ae5d30fc7a9f369ceaaaafed2b6096f706f65) |
| callbackWrapToZeroRecipientReverts | A callback wrap to the zero address reverts. | [Verified](https://prover.certora.com/output/6893/cae6e72efefc4b6e899ffde95d795de7?anonymousKey=f21ae5d30fc7a9f369ceaaaafed2b6096f706f65) |
| callbackWrapRespectsSupplyCap | A callback wrap never pushes `underlying_held / rate` above the uint64 maximum. | [Verified](https://prover.certora.com/output/6893/cae6e72efefc4b6e899ffde95d795de7?anonymousKey=f21ae5d30fc7a9f369ceaaaafed2b6096f706f65) |

### Unwrapping (`wrapper_unwrap`)

| Rule | Property | Result |
|---|---|---|
| unwrapBurnsAllOrNothingAndRecordsRequest | An unwrap burns exactly `x` or nothing, records the request under a fresh id, makes the burned amount publicly decryptable and moves no underlying. | [Verified](https://prover.certora.com/output/6893/496a6afdc2254fd180a5a4adc0dcaa0c?anonymousKey=db57721f7baac4cdb5ab66fcdfc97c0d5a053a2d) |
| unwrapToZeroReceiverReverts | The receiver cannot be the zero address. | [Verified](https://prover.certora.com/output/6893/214945c55b08424c9ccff8236cf0e638?anonymousKey=e01fc82ecbe36abdefea60946f6835520ea80138) |
| unwrapRequiresHolderOrLiveOperator | Only the holder or an unexpired operator can unwrap. | [Verified](https://prover.certora.com/output/6893/214945c55b08424c9ccff8236cf0e638?anonymousKey=e01fc82ecbe36abdefea60946f6835520ea80138) |
| unwrapWithHandleRequiresCallerAccess | Unwrapping an existing encrypted amount needs the caller's permission on it. | [Verified](https://prover.certora.com/output/6893/214945c55b08424c9ccff8236cf0e638?anonymousKey=e01fc82ecbe36abdefea60946f6835520ea80138) |
| finalizePaysRecordedReceiverOnce | Finalization pays `decrypted * rate` to the recorded receiver and deletes the request. | [Verified](https://prover.certora.com/output/6893/496a6afdc2254fd180a5a4adc0dcaa0c?anonymousKey=db57721f7baac4cdb5ab66fcdfc97c0d5a053a2d) |
| finalizeRequiresAcceptedProof | Finalization reverts without an accepted decryption proof. | [Verified](https://prover.certora.com/output/6893/214945c55b08424c9ccff8236cf0e638?anonymousKey=e01fc82ecbe36abdefea60946f6835520ea80138) |
| finalizeUnknownRequestReverts | Finalizing an unknown request reverts. | [Verified](https://prover.certora.com/output/6893/214945c55b08424c9ccff8236cf0e638?anonymousKey=e01fc82ecbe36abdefea60946f6835520ea80138) |
| finalizeTwiceReverts | A second finalization of the same request reverts. | [Verified](https://prover.certora.com/output/6893/214945c55b08424c9ccff8236cf0e638?anonymousKey=e01fc82ecbe36abdefea60946f6835520ea80138) |
| finalizeOutcomeIndependentOfCaller | The outcome of a finalization does not depend on who calls it. | [Verified](https://prover.certora.com/output/6893/214945c55b08424c9ccff8236cf0e638?anonymousKey=e01fc82ecbe36abdefea60946f6835520ea80138) |
| requestsChangeOnlyByUnwrapAndFinalize | Requests are created only by unwrap and removed only by finalization, and are never overwritten. | [Verified](https://prover.certora.com/output/6893/214945c55b08424c9ccff8236cf0e638?anonymousKey=e01fc82ecbe36abdefea60946f6835520ea80138) |
| pendingRequestIsFinalizable | A pending request with an accepted proof can always be finalized. | [Verified](https://prover.certora.com/output/6893/496a6afdc2254fd180a5a4adc0dcaa0c?anonymousKey=db57721f7baac4cdb5ab66fcdfc97c0d5a053a2d) |

### Confidential transfers (`wrapper_transfer`)

The rules cover all four transfer kinds, each with and without a memo, through the dispatcher in `setup/transfers.spec`.

| Rule | Property | Result |
|---|---|---|
| transferDoesNotDependOnSecrets | Whether a transfer reverts depends only on public conditions, not on balances or the encrypted amount. | [Verified](https://prover.certora.com/output/6893/16573dd7ad954cd89a7857133721ddd6?anonymousKey=b4947bfa2327a72eacea2913f6d083f71245092b) |
| transferFromDoesNotDependOnSecrets | The same for an operator transfer. | [Verified](https://prover.certora.com/output/6893/c4a5684f80594ae29ddd4dd82e743941?anonymousKey=6b39b2cfc6a99c83cd1660700df0d1321849c7e6) |
| transferConservesValueBetweenParties | The sender loses and the recipient gains exactly the returned amount. | [Verified](https://prover.certora.com/output/6893/503a6c4d62624ac7b431abaed9702f98?anonymousKey=06c4b43583cbdc3933867f40e16e7562d6859554) |
| insufficientBalanceTransfersZero | Asking for more than the balance moves nothing and returns 0. | [Verified](https://prover.certora.com/output/6893/503a6c4d62624ac7b431abaed9702f98?anonymousKey=06c4b43583cbdc3933867f40e16e7562d6859554) |
| sufficientBalanceTransferMovesFullAmount | An affordable request moves the full amount. | [Verified](https://prover.certora.com/output/6893/503a6c4d62624ac7b431abaed9702f98?anonymousKey=06c4b43583cbdc3933867f40e16e7562d6859554) |
| selfTransferIsValuePreserving | A self-transfer leaves the balance unchanged. | [Verified](https://prover.certora.com/output/6893/503a6c4d62624ac7b431abaed9702f98?anonymousKey=06c4b43583cbdc3933867f40e16e7562d6859554) |
| uninvolvedBalancesUnchanged | A transfer writes only the sender's and the recipient's balances. | [Verified](https://prover.certora.com/output/6893/d706598edc4344618b1306ee50c842cf?anonymousKey=c9219a49066dabb92cb22acf9c4924571006b8db) |
| publicTransferEntrypointsCannotMintOrBurn | Transfer entry points reject the zero address on either side and keep the supply unchanged. | [Verified](https://prover.certora.com/output/6893/503a6c4d62624ac7b431abaed9702f98?anonymousKey=06c4b43583cbdc3933867f40e16e7562d6859554) |
| operatorEntriesChangeOnlyByTheirHolder | Only a holder can change its own operator authorizations. | [Verified](https://prover.certora.com/output/6893/d706598edc4344618b1306ee50c842cf?anonymousKey=c9219a49066dabb92cb22acf9c4924571006b8db) |
| setOperatorEffects | `setOperator` reverts exactly for the zero address or the caller itself, and otherwise sets only that entry. | [Verified](https://prover.certora.com/output/6893/d706598edc4344618b1306ee50c842cf?anonymousKey=c9219a49066dabb92cb22acf9c4924571006b8db) |
| balanceDecreasesOnlyThroughHolderOrOperator | A balance decreases only through its holder or an unexpired operator. | [Verified](https://prover.certora.com/output/6893/503a6c4d62624ac7b431abaed9702f98?anonymousKey=06c4b43583cbdc3933867f40e16e7562d6859554) |

### Transfer-and-call (`wrapper_callback`)

| Rule | Property | Result |
|---|---|---|
| andcallRefundBoundedByAmountCredited | The refund is zero or the full amount sent, and the net amount does not underflow. | [Verified](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade) |
| andCallHookAmountIsActuallyTransferred | The receiver hook gets the amount actually moved, not the amount requested. | [Verified](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade) |
| andCallEoaReceiverAcceptsUnconditionally | A recipient without code is not called and keeps the whole amount. | [Verified](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade) |
| receiverAcceptanceSignalFailsClosed | The recipient keeps value only if its answer decrypts to true and it may use that answer. Otherwise the amount is refunded. | [Verified](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade) |
| receiverHookAmountPreauthorizedForReceiver | When the hook runs, the recipient already has permission on the amount and its new balance. | [Verified](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade) |
| transferAndCallToContractCanBeRefunded | Witness: a transfer-and-call can end fully refunded. | [Verified](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade) (witness found) |
| transferAndCallToContractCanBeAccepted | Witness: a transfer-and-call can end with the receiver keeping the amount. | [Verified](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade) (witness found) |
| accountsCanShareBalanceHandle | Witness: two accounts can end with the same balance handle, since handles are deterministic. | [Verified](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade) (witness found) |
| transferToTokenContractStrandsCollateral | No transfer leaves a confidential balance on the wrapper's own address. | **[Violated](https://prover.certora.com/output/6893/3292abf5f57446228346a204f06922d3?anonymousKey=130f18dd9e38adb7410be3eb7578c08995a37ade)**, [open question 2](#2-confidential-tokens-sent-to-the-wrappers-own-address-are-stranded) |

### ACL permissions on encrypted handles (`wrapper_acl`)

| Rule | Property | Result |
|---|---|---|
| storedBalanceHandlesRemainAclAccessible | Every stored balance handle stays usable by the wrapper and by its holder. | [Verified](https://prover.certora.com/output/6893/56862ffe3ede4e74ab3fe74f2c46a9d0?anonymousKey=e3313e8688f5576364207123adad93ac5347b093) |
| storedTotalSupplyHandleRemainsAclAccessible | The total-supply handle stays usable by the wrapper. | [Verified](https://prover.certora.com/output/6893/56862ffe3ede4e74ab3fe74f2c46a9d0?anonymousKey=e3313e8688f5576364207123adad93ac5347b093) |
| transferFromRequiresHolderOrUnexpiredOperator | Transferring for someone else needs an unexpired operator authorization. | [Verified](https://prover.certora.com/output/6893/56862ffe3ede4e74ab3fe74f2c46a9d0?anonymousKey=e3313e8688f5576364207123adad93ac5347b093) |
| handleAmountTransfersRequireCallerAcl | Transferring an existing encrypted amount needs the caller's permission on it. | [Verified](https://prover.certora.com/output/6893/56862ffe3ede4e74ab3fe74f2c46a9d0?anonymousKey=e3313e8688f5576364207123adad93ac5347b093) |
| noCrossAccountBalanceAclGrants | A transfer gives no third party, and neither party, permission on someone else's balance. | [Verified](https://prover.certora.com/output/6893/3c7eaa7c14e34068911df2526d0018fe?anonymousKey=2fa544313734539d299010022395a154b1d3b03a) |
| disclosureRequiresCallerAllowance | Requesting public disclosure needs the caller's permission on the handle. | [Verified](https://prover.certora.com/output/6893/56862ffe3ede4e74ab3fe74f2c46a9d0?anonymousKey=e3313e8688f5576364207123adad93ac5347b093) |
| returnedHandleUsableByCaller | The caller can use the amount handle a transfer returns. | [Verified](https://prover.certora.com/output/6893/56862ffe3ede4e74ab3fe74f2c46a9d0?anonymousKey=e3313e8688f5576364207123adad93ac5347b093) |
| transientAllowanceCannotBeEscalatedToPublicDisclosure | A transient permission is not enough to request public disclosure. | **[Violated](https://prover.certora.com/output/6893/56862ffe3ede4e74ab3fe74f2c46a9d0?anonymousKey=e3313e8688f5576364207123adad93ac5347b093)**, [open question 1](#1-a-transient-permission-is-enough-to-make-an-amount-publicly-decryptable) |

### Token parameters (`wrapper_params`)

| Rule | Property | Result |
|---|---|---|
| constructorDerivesDecimalsAndRate | The constructor gives either rate 1 with at most 6 decimals, or 6 decimals with a power-of-ten rate above 1. | [Verified](https://prover.certora.com/output/6893/ee1ceb719e1248179212d396e015bf88?anonymousKey=d5e7caee49ae5819361043398eb3d578e92d1da4) |
| tokenParametersNeverChange | The underlying, the decimals and the rate never change. | [Verified](https://prover.certora.com/output/6893/ee1ceb719e1248179212d396e015bf88?anonymousKey=d5e7caee49ae5819361043398eb3d578e92d1da4) |
| advertisesTokenWrapperAndReceiverInterfaces | `supportsInterface` is true for ERC-7984, the wrapper, ERC-1363 receiver and ERC-165, and false for `0xffffffff`. | [Verified](https://prover.certora.com/output/6893/474eb454bf3a4336840ec12db7e06f21?anonymousKey=fe5d84c069ae0f295ccfd9d85678fa3522e73b22) |

### Probes (`probe_constructor`)

These are not properties. They show that the constructor can reach both outcomes that
`constructorDerivesDecimalsAndRate` covers: 6 decimals with rate 10^12, and 2 decimals with rate 1. Each invariant
denies one outcome and is expected to be VIOLATED, and both were
([report](https://prover.certora.com/output/6893/d3c9f17189e54b159acc238b5ab18175?anonymousKey=5695f583d278a2f217549e5300ed6dd9b7fba79e)).

## Soundness of the models

The Prover can only run code it has. The FHEVM ACL, the FHE coprocessor and the KMS verifier sit at fixed addresses
outside this repository, and the underlying token and the transfer-and-call receivers are arbitrary contracts. The
specs therefore replace each of them with a model, written as a summary. A model that leaves out a behaviour of the
real contract can make a rule pass that would fail on chain, so each model below is either checked against the real
code or stated as an assumption.

**Dropped reverts.** Most gaps below are reverts that the real contract has and the model does not. A dropped revert
only adds executions: the rules then check every execution the real code has, and some it does not. Rules about what a
successful call does, and rules that a call must revert, stay sound. Rules that assert a call does *not* revert hold
only up to the dropped reverts. These are `transferDoesNotDependOnSecrets` and `transferFromDoesNotDependOnSecrets`
(the ACL, FHE and input-proof reverts) and `pendingRequestIsFinalizable` (the KMS check and the token transfer).

### The models and their gaps

- **ACL permissions** (`setup/fhe.spec`, replacing `Impl.allow`, `allowTransient`, `isAllowed`, `persistAllowed`,
  `makePubliclyDecryptable` and `isPubliclyDecryptable`). Checked against the FHEVM ACL (`host_acl`, below). Gaps:
  the model drops the ACL's reverts (while paused, for a caller on its deny list, for a caller that may not use the
  handle), and it never removes a transient permission within a transaction, while anyone can clear them all with the
  ACL's `cleanTransientStorage`.
- **FHE operations** (`setup/fhe.spec`, replacing `Impl.add`, `sub`, `ge`, `le`, `eq`, `ne`, `min`, `max`, `select`,
  `trivialEncrypt` and `verify`). Partly checked against the FHEVM executor (`host_executor`, below): who may use each
  result, and when each operation reverts. Gaps:
  - the model drops the executor's reverts: an operand the caller may not use, an operand of the wrong type, and the
    limits on FHE work (HCU) per transaction and per block (A11);
  - the plaintext results are computed off-chain by the coprocessor. The model takes them as exact arithmetic modulo
    2^64 with exact comparisons and select, and no rule checks that;
  - handles are taken as collision-free, which is a property of keccak256, and as depending only on the operation and
    its operands. Real handles also hash the chain id, the previous block hash and the timestamp, so the model gives
    equal handles to equal computations in different blocks (A10);
  - every input proof is accepted (A11). The transient permission that the user gets on a verified input comes from
    `Impl.verify` in `@fhevm/solidity`; it was read from the code, not checked by a rule.
- **KMS decryption proofs** (`FHE.checkSignatures`). Not checked. An accepted proof is taken to certify the true
  decrypted value (A6), and the check reverts only when the proof is rejected.
- **Underlying token** (`setup/underlying.spec`, replacing `SafeERC20.safeTransfer`, `safeTransferFrom`, `balanceOf`
  and `approve`). Not checkable: the token is not known. The model is a standard ERC-20 that moves exactly the nominal
  amount, with no fee, no rebasing and no callback into the wrapper (A13). For a callback wrap, the token is taken to
  pay before it calls back (A4). The wrapper mints without checking that the tokens arrived, so solvency depends on
  this behaviour of the token.
- **Transfer-and-call receiver** (`setup/base.spec`, replacing `onConfidentialTransferReceived`). Not checkable: the
  receiver is not known. The model reverts or returns an answer and changes no state (A12): it does not reenter the
  wrapper, spend what it received or call the ACL's `cleanTransientStorage`. The best-effort refund that ERC7984
  documents, for a receiver that spends the amount and then answers false, is not covered.

### Checks of the FHE model against the host contracts

These rules run on the real FHEVM host contracts and check what the wrapper specs take from the ACL and FHE-operation
models:

- **Effects.** Each permission grant has exactly the effect the model gives it: it grants the permission it names and
  changes no other permission. Each FHE operation the wrapper uses gives its caller a transient permission on the
  result, as the model does. A model that granted fewer or more permissions than the real contract could make the ACL
  rules of the wrapper pass wrongly. That an operation grants nothing else is read from the executor's code, which
  calls the ACL only to grant that one permission; no rule checks it.
- **Reverts.** Each grant reverts exactly under the listed conditions. An operation reverts when the caller may not use
  an operand, and on operands the caller may use, of the right type, it reverts only while the ACL is paused, when the
  HCU limit refuses, or in block 0, which has no transactions. So the gaps listed above are all the reverts the model
  drops for these operations.
- **Permanence.** No ACL entry point removes a persistent permission or a public-decryption flag, which the wrapper
  specs rely on. The same rule for transient permissions is violated, as expected, by `cleanTransientStorage`: that is
  the gap listed above.

ACL (`host_acl`):

| Rule | Property | Result |
|---|---|---|
| isAllowedIsTransientOrPersistent | `isAllowed` is the transient or the persistent permission. | [Verified](https://prover.certora.com/output/6893/8e7fa5f558c0499690af01941fb5014c?anonymousKey=276b9953c627fcf8b5c9655da03299653b494050) |
| allowGrantsOnlyThatPersistentPermission | `allow` grants exactly the persistent permission it names, and changes no other permission or public flag. | [Verified](https://prover.certora.com/output/6893/7c47c8e8f1814fb9bb6348c75c774f41?anonymousKey=cd449604cb34b23bd3ffefd267cb68246dbad542) |
| allowRevertsExactlyWhen | `allow` reverts exactly while the ACL is paused, when the caller is on the deny list, or when the caller may not use the handle. | [Verified](https://prover.certora.com/output/6893/56fd799d408548c8a2700db8f59ada00?anonymousKey=a7cd9f2424d161d071202df4dcb936e56cddfcdf) |
| allowTransientGrantsOnlyThatTransientPermission | `allowTransient` grants exactly the transient permission it names, and changes nothing else (H1). | [Verified](https://prover.certora.com/output/6893/2384fd680d7145b284904af58140074c?anonymousKey=1b04d42c3cd9c8d7ba6c15a1cc56541893fdf35b) |
| allowTransientRevertsExactlyWhen | `allowTransient` reverts exactly while the ACL is paused, or when a caller other than the executor is on the deny list or may not use the handle. | [Verified](https://prover.certora.com/output/6893/64d8d9a1120e459bbed2dcf0266edbda?anonymousKey=29c4c4404077c50b24de816db8136da3779c25e5) |
| allowForDecryptionPublishesOnlyThatHandle | `allowForDecryption` makes exactly that handle publicly decryptable, and changes no permission. | [Verified](https://prover.certora.com/output/6893/196a2708a3a24450955109704f5b6f0b?anonymousKey=16b0927c41ad79edc8ff9a45152b6375dec2e545) |
| allowForDecryptionRevertsExactlyWhen | `allowForDecryption` reverts exactly while the ACL is paused, when the caller is on the deny list, or when the caller may not use the handle. | [Verified](https://prover.certora.com/output/6893/400f89af810b4fa69a7965fd248bbec4?anonymousKey=53aa15724fdf08c36b4667ae2ad55bdb6b15a42a) |
| persistentPermissionsAndPublicFlagsAreNeverRemoved | No entry point removes a persistent permission or a public-decryption flag. | [Verified](https://prover.certora.com/output/6893/949c599b00844b03af86962a11c23c1b?anonymousKey=268c825548bf93e4ce9a843305999616825ca29e) |
| transientPermissionsAreNeverRemoved | No entry point removes a transient permission within a transaction. | **[Violated](https://prover.certora.com/output/6893/8835729f21bf46beaa27c0328799c1d9?anonymousKey=2131a36103b46c71f9a9c54edc76af96f4be16d5)**, as expected: `cleanTransientStorage` clears them all |

Executor (`host_executor`):

| Rule | Property | Result |
|---|---|---|
| binaryResultIsTransientlyAllowedToCaller | The result of `add`, `sub`, `ge`, `le`, `eq`, `ne`, `min` and `max` is transiently allowed to the caller. | [Verified](https://prover.certora.com/output/6893/328996f90a4b441aa55c353904b4de30?anonymousKey=11a629b2ce695bc87785952f2c02ff169463d8e3) |
| selectResultIsTransientlyAllowedToCaller | The result of `select` is transiently allowed to the caller. | [Verified](https://prover.certora.com/output/6893/551b6f79ed4a45118dac7c902a1fbdbe?anonymousKey=8b5e7a461b0c407263cc7e2be31b601b04851623) |
| trivialEncryptResultIsTransientlyAllowedToCaller | A trivial encryption is transiently allowed to the caller. | [Verified](https://prover.certora.com/output/6893/1965f8a49dd24045b96b2d4a1fc37e66?anonymousKey=9b5a80e81e52d0731123aa1bfd4cc39c28864775) |
| verifiedInputIsTransientlyAllowedToCaller | A verified input is transiently allowed to the calling contract. | [Verified](https://prover.certora.com/output/6893/9becfedfc02247b0802fbe0c6e0235e7?anonymousKey=ed3b477d188de66823de2e3d887e2012505aa7fd) |
| binaryOpRevertsWhenCallerMayNotUseAnOperand | A binary operation reverts when the caller may not use an operand handle. | [Verified](https://prover.certora.com/output/6893/1115d37ebb3a40728d998a7a1b007bbd?anonymousKey=fbe6cc64ef9a38486e63c74f0f6345612b5ea3b8) |
| selectRevertsWhenCallerMayNotUseAnOperand | `select` reverts when the caller may not use an operand handle. | [Verified](https://prover.certora.com/output/6893/9c19aca71dc64b56b58fed2b5b5626a9?anonymousKey=30a589d26d911f0af4d88dd55ea7daf31e861e87) |
| binaryOpRevertsOnlyForListedReasons | With euint64 operands the caller may use, a binary operation reverts only while the ACL is paused, when the HCU limit refuses, or in block 0. | [Verified](https://prover.certora.com/output/6893/52bcb5517e1642dc964c69ad1d64cde7?anonymousKey=ff8036f41335167ca76570eef91abe641174114b) |
| selectRevertsOnlyForListedReasons | With a usable ebool condition and usable euint64 branches, `select` reverts only for the same reasons. | [Verified](https://prover.certora.com/output/6893/544600ceb38a47e9b94607423fdbd708?anonymousKey=1515dfd77f8cd6e461df50e191d32c0b007a2d29) |
| trivialEncryptRevertsOnlyForListedReasons | A trivial encryption of an ebool or euint64 value in range reverts only for the same reasons. | [Verified](https://prover.certora.com/output/6893/1e2866fb52b345e38e292fecf0c69ccd?anonymousKey=f67636414526ae762837fba7ca3ee6b472f66693) |

The limits of these checks:

- They run on the host contracts that `@fhevm/host-contracts-cleartext` 0.13.0-1 ships in `src/contracts/`, with a
  stand-in for the deployment-generated address file. A network that runs other versions needs them rerun.
- An upgrade of the ACL or the executor by their owner is outside them: the ACL rules leave out `upgradeToAndCall`.
- The executor checks cover the euint64 and ebool operands the wrapper uses, not other types.
- The executor's calls to the ACL use the model, with the revert condition and the effect that the ACL rules prove.
  The HCU limit and the input verifier may refuse or accept, which covers every answer (H2).
- `allowTransientGrantsOnlyThatTransientPermission` assumes that the ACL's list of transient permissions is shorter
  than 2^64 and that no permission key is below 2^64 (H1). Without it the Prover starts from transient storage that no
  transaction can have.

## Assumptions

[ASSUMPTIONS.md](ASSUMPTIONS.md) lists every assumption with the rules that use it: A1 to A16 for the wrapper specs, H1
and H2 for the checks of the host contracts. The assumptions about external code (A4, A6, A10 to A13) are described
with their models [above](#soundness-of-the-models). The others:

- **Self-calls.** The wrapper never calls its own entry points, is not its own underlying, is not the sender of an
  ERC-1363 callback, and is not the receiver of an unwrap request it pays (A2, A3, A5, A7).
- **Transactions.** The zero address sends no transaction (A1).
- **Finalization.** `pendingRequestIsFinalizable` assumes that the token accepts the payout and that the receiver's
  balance does not overflow (A8).
- **Input proofs.** Some rules name the amount through a verified input and therefore require a non-empty proof; the
  existing-handle form is covered by other rules (A9).
- **Prover bounds.** Loops run at most 3 iterations, and hashed data is at most 1024 bytes (A14, A15).
- **Harness.** Name, symbol and contract URI are empty (A16).

Not covered: name, symbol and contract URI, and fee-on-transfer or rebasing underlying tokens, which the wrapper
documents as unsupported.
