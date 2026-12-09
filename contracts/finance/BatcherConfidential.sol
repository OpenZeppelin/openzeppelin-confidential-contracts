// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.5.3) (finance/BatcherConfidential.sol)

pragma solidity ^0.8.26;

import {FHE, euint64, ebool} from "@fhevm/solidity/lib/FHE.sol";
import {IERC20} from "@openzeppelin/contracts/interfaces/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ERC165Checker} from "@openzeppelin/contracts/utils/introspection/ERC165Checker.sol";
import {LowLevelCall} from "@openzeppelin/contracts/utils/LowLevelCall.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IERC7984ERC20Wrapper} from "./../interfaces/IERC7984ERC20Wrapper.sol";
import {IERC7984Receiver} from "./../interfaces/IERC7984Receiver.sol";
import {ERC7984ERC20Wrapper} from "./../token/ERC7984/extensions/ERC7984ERC20Wrapper.sol";
import {FHESafeMath} from "./../utils/FHESafeMath.sol";
import {HandleHelper} from "./../utils/HandleHelper.sol";

/**
 * @dev `BatcherConfidential` is a batching primitive that enables routing between two {ERC7984ERC20Wrapper} contracts
 * (with distinct underlying tokens) via a non-confidential route. Users deposit {fromToken} into the batcher and receive
 * {toToken} in exchange. Deposits are made by using `ERC7984` transfer and call functions such as {ERC7984-confidentialTransferAndCall}.
 *
 * Developers must implement the virtual function {_executeRoute} to perform the batch's route. This function is called
 * once the batch deposits are unwrapped into the underlying tokens. The function should swap the underlying {fromToken} for
 * underlying {toToken}. If an issue is encountered, the function should return {ExecuteOutcome.Cancel} to cancel the batch.
 *
 * Developers must also implement the virtual function {routeDescription} to provide a human readable description of the batch's route.
 *
 * Claim outputs are rounded down. This may result in small deposits being rounded down to 0 if the exchange rate is less than 1:1.
 * {toToken} dust from rounding down will accumulate in the batcher over time.
 *
 * NOTE: The batcher does not support {ERC7984ERC20Wrapper} contracts prior to v0.4.0.
 *
 * NOTE: If a wrapper from another library is used, developers should override {_isFromTokenPendingUnwrapRequest} to properly
 * fetch the unwrap request state. If not overridden, the batcher will allow batches to consume underlying {fromToken} even if
 * the unwrap request finalization for that batch fails.
 *
 * NOTE: The batcher could be used to maintain confidentiality of deposits--by default there are no confidentiality guarantees.
 * If desired, developers should consider restricting certain functions to increase confidentiality.
 *
 * WARNING: The {toToken} and {fromToken} must be carefully inspected to ensure proper capacity is maintained. If {toToken} or
 * {fromToken} are filled--resulting in denial of service--batches could get bricked. The batcher would be unable to wrap
 * underlying tokens into {toToken}. Further, if {fromToken} is also filled, cancellation would also fail on rewrap.
 */
abstract contract BatcherConfidential is ReentrancyGuardTransient, IERC7984Receiver {
    using HandleHelper for euint64;

    /// @dev Enum representing the lifecycle state of a batch.
    enum BatchState {
        Pending, // Batch is active and accepting deposits (batchId == currentBatchId)
        Dispatched, // Batch has been dispatched but not yet finalized
        Finalized, // Batch is complete, users can claim their tokens
        Canceled // Batch is canceled, users can claim their refund
    }

    /// @dev Enum representing the outcome of a route execution in {_executeRoute}.
    enum ExecuteOutcome {
        Complete, // Route execution is complete. Full balance of underlying {toToken} is assigned to the batch.
        Partial, // Route execution is incomplete and will be called again. Intermediate steps *must* not result in underlying {toToken} being transferred into the batcher.
        Cancel // Route execution failed. Batch is canceled. Underlying {fromToken} is rewrapped.
    }

    struct Batch {
        euint64 totalDeposits;
        bytes32 unwrapRequestId;
        uint64 exchangeRate;
        bool canceled;
        mapping(address => euint64) deposits;
    }

    IERC7984ERC20Wrapper private immutable _fromToken;
    IERC7984ERC20Wrapper private immutable _toToken;
    mapping(uint256 => Batch) private _batches;
    mapping(address => euint64) private _pendingRefunds;
    uint256 private _currentBatchId;

    /// @dev Emitted when a batch with id `batchId` is dispatched via {dispatchBatch}.
    event BatchDispatched(uint256 indexed batchId);

    /// @dev Emitted when a batch with id `batchId` is canceled.
    event BatchCanceled(uint256 indexed batchId);

    /// @dev Emitted when a batch with id `batchId` is finalized with an exchange rate of `exchangeRate`.
    event BatchFinalized(uint256 indexed batchId, uint64 exchangeRate);

    /// @dev Emitted when an `account` joins a batch with id `batchId` with a deposit of `amount`.
    event Joined(uint256 indexed batchId, address indexed account, euint64 amount);

    /// @dev Emitted when an `account` claims their `amount` from batch with id `batchId`.
    event Claimed(uint256 indexed batchId, address indexed account, euint64 amount);

    /// @dev Emitted when an `account` quits a batch with id `batchId`, sending `amount` to `recipient`.
    event Quit(uint256 indexed batchId, address indexed account, address indexed recipient, euint64 amount);

    /// @dev Emitted when an `account` claims their pending refund, sending `amount` to `recipient`.
    event RefundClaimed(address indexed account, address indexed recipient, euint64 amount);

    /// @dev The `batchId` does not exist. Batch IDs start at 1 and must be less than or equal to {currentBatchId}.
    error BatchNonexistent(uint256 batchId);

    /// @dev The `account` has a zero deposits in batch `batchId`.
    error ZeroDeposits(uint256 batchId, address account);

    /**
     * @dev The batch `batchId` is in the state `current`, which is invalid for the operation.
     * The `expectedStates` is a bitmap encoding the expected/allowed states for the operation.
     *
     * See {_encodeStateBitmap}.
     */
    error BatchUnexpectedState(uint256 batchId, BatchState current, bytes32 expectedStates);

    /**
     * @dev The exchange rate must be non-zero and pass {_validateExchangeRate}, and the wrapped
     * amount of {toToken} must be less than or equal to `type(uint64).max`.
     */
    error InvalidExchangeRate(uint256 batchId, uint256 totalDeposits, uint64 exchangeRate);

    /// @dev The caller is not authorized to call this function.
    error Unauthorized();

    /// @dev The given `token` does not support `IERC7984ERC20Wrapper` via `ERC165`.
    error InvalidWrapperToken(address token);

    /// @dev The underlying wrapper tokens are the same.
    error DuplicateUnderlyingTokens();

    /// @dev Intermediate steps must not result in underlying {toToken} being transferred to or from the batcher.
    error IntermediateStepToTokenBalanceChanged(uint256 batchId);

    constructor(IERC7984ERC20Wrapper fromToken_, IERC7984ERC20Wrapper toToken_) {
        require(
            ERC165Checker.supportsInterface(address(fromToken_), type(IERC7984ERC20Wrapper).interfaceId),
            InvalidWrapperToken(address(fromToken_))
        );
        require(
            ERC165Checker.supportsInterface(address(toToken_), type(IERC7984ERC20Wrapper).interfaceId),
            InvalidWrapperToken(address(toToken_))
        );
        require(fromToken_.underlying() != toToken_.underlying(), DuplicateUnderlyingTokens());

        _fromToken = fromToken_;
        _toToken = toToken_;
        _currentBatchId = 1;

        SafeERC20.forceApprove(IERC20(fromToken().underlying()), address(fromToken()), type(uint256).max);
        SafeERC20.forceApprove(IERC20(toToken().underlying()), address(toToken()), type(uint256).max);
    }

    /**
     * @dev Claim the `toToken` corresponding to `account`'s deposit in batch with id `batchId`.
     *
     * NOTE: This function is not gated and can be called by anyone. Claims could be frontrun.
     */
    function claim(uint256 batchId, address account) public virtual nonReentrant returns (euint64) {
        return _claim(batchId, account);
    }

    /**
     * @dev Quit the batch with id `batchId`, attempting to return the caller's deposit to `recipient`.
     * This can only be called if the batch has not yet been dispatched or if the batch was canceled.
     *
     * If the {fromToken} transfer returns 0, no amount is deducted and the caller can retry with another recipient.
     *
     * NOTE: Developers should consider adding additional restrictions to {_quit}
     * if maintaining confidentiality of deposits is critical to the application.
     *
     * WARNING: {dispatchBatch} may fail if an incompatible version of {ERC7984ERC20Wrapper} is used.
     * This function must be unrestricted in cases where batch dispatching fails.
     */
    function quit(uint256 batchId, address recipient) public virtual nonReentrant returns (euint64) {
        return _quit(batchId, msg.sender, recipient);
    }

    /**
     * @dev Claim the caller's {pendingRefund}, sending it to `recipient`.
     *
     * If the {fromToken} transfer returns 0, no amount is deducted and the caller can retry with another recipient.
     */
    function claimRefund(address recipient) public virtual nonReentrant returns (euint64) {
        return _claimRefund(msg.sender, recipient);
    }

    /**
     * @dev Permissionless function to dispatch the current batch. Increments the {currentBatchId}.
     *
     * NOTE: Developers should consider adding additional restrictions to this function
     * if maintaining confidentiality of deposits is critical to the application.
     */
    function dispatchBatch() public virtual {
        uint256 batchId = _getAndIncreaseBatchId();

        euint64 amountToUnwrap = totalDeposits(batchId);
        if (!FHE.isInitialized(amountToUnwrap)) amountToUnwrap = FHE.asEuint64(0);

        FHE.allowTransient(amountToUnwrap, address(fromToken()));
        _batches[batchId].unwrapRequestId = fromToken().unwrap(
            address(this),
            address(this),
            amountToUnwrap.toExternal(),
            ""
        );

        emit BatchDispatched(batchId);
    }

    /**
     * @dev Dispatch batch callback callable by anyone. This function finalizes the unwrap of {fromToken}
     * and calls {_executeRoute} to perform the batch's route. If `_executeRoute` returns `ExecuteOutcome.Partial`,
     * this function should be called again with the same `batchId`, `unwrapAmountCleartext`, and `decryptionProof`.
     */
    function dispatchBatchCallback(
        uint256 batchId,
        uint64 unwrapAmountCleartext,
        bytes calldata decryptionProof
    ) public virtual nonReentrant {
        _validateStateBitmap(batchId, _encodeStateBitmap(BatchState.Dispatched));

        bytes32 unwrapRequestId_ = unwrapRequestId(batchId);
        // finalize unwrap call will fail if already called by this contract or by anyone else
        try IERC7984ERC20Wrapper(fromToken()).finalizeUnwrap(unwrapRequestId_, unwrapAmountCleartext, decryptionProof) {
            // No need to validate input since `finalizeUnwrap` request succeeded
        } catch (bytes memory reason) {
            // Only an already finalized request is safe to skip. Any other failure means no underlying was received,
            // and the route would spend underlying that belongs to other batches. An empty batch has nothing to
            // receive and cancels below.
            if (unwrapAmountCleartext != 0 && _isFromTokenPendingUnwrapRequest(unwrapRequestId_)) {
                LowLevelCall.bubbleRevert(reason);
            }

            // Must validate input since `finalizeUnwrap` request failed
            bytes32[] memory handles = new bytes32[](1);
            handles[0] = euint64.unwrap(fromToken().unwrapAmount(unwrapRequestId_));
            FHE.checkSignatures(handles, abi.encode(unwrapAmountCleartext), decryptionProof);
        }

        uint256 beforeUnderlyingToTokenBalance;

        ExecuteOutcome outcome;
        if (unwrapAmountCleartext == 0) {
            outcome = ExecuteOutcome.Cancel;
        } else {
            beforeUnderlyingToTokenBalance = IERC20(toToken().underlying()).balanceOf(address(this));
            outcome = _executeRoute(batchId, unwrapAmountCleartext);
        }

        if (outcome == ExecuteOutcome.Complete) {
            uint256 swappedAmount = IERC20(toToken().underlying()).balanceOf(address(this));

            // If wrapper is full, this reverts. Will brick batcher.
            // If output is less than toToken().rate() batch can never be finalized.
            // Any dust left after (amount % toToken().rate()) goes to the next batch.
            toToken().wrap(address(this), swappedAmount);

            uint256 wrappedAmount = swappedAmount / toToken().rate();
            uint64 exchangeRate_ = SafeCast.toUint64(
                Math.mulDiv(wrappedAmount, uint256(10) ** exchangeRateDecimals(), unwrapAmountCleartext)
            );

            // Ensure valid exchange rate and that user outputs will not overflow
            require(
                exchangeRate_ != 0 && _validateExchangeRate(exchangeRate_) && wrappedAmount <= type(uint64).max,
                InvalidExchangeRate(batchId, unwrapAmountCleartext, exchangeRate_)
            );
            _batches[batchId].exchangeRate = exchangeRate_;

            emit BatchFinalized(batchId, exchangeRate_);
        } else if (outcome == ExecuteOutcome.Cancel) {
            // rewrap tokens so that users can quit and receive their original deposit back.
            // This assumes that the unwrap was successful and that the batch has not executed any route logic.
            fromToken().wrap(address(this), unwrapAmountCleartext * fromToken().rate());
            _batches[batchId].canceled = true;

            emit BatchCanceled(batchId);
        } else if (outcome == ExecuteOutcome.Partial) {
            require(
                IERC20(toToken().underlying()).balanceOf(address(this)) == beforeUnderlyingToTokenBalance,
                IntermediateStepToTokenBalanceChanged(batchId)
            );
        }
    }

    /**
     * @dev See {IERC7984Receiver-onConfidentialTransferReceived}.
     *
     * Deposit {fromToken} into the current batch.
     *
     * If the deposit cannot be joined (i.e. the batch's total deposits would overflow), the received amount is added
     * to the {pendingRefund} of `from`, which can be claimed with {claimRefund}.
     *
     * NOTE: See {_claim} to understand how the {toToken} amount is calculated. Claim amounts are rounded down. Small
     * deposits may be rounded down to 0 if the exchange rate is less than 1:1.
     */
    function onConfidentialTransferReceived(
        address,
        address from,
        euint64 amount,
        bytes calldata
    ) external nonReentrant returns (bytes4) {
        require(msg.sender == address(fromToken()), Unauthorized());
        (, euint64 joinedAmount) = _join(from, amount);
        _increasePendingRefund(from, FHE.sub(amount, joinedAmount));

        return IERC7984Receiver.onConfidentialTransferReceived.selector;
    }

    /// @dev Batcher from token. Users deposit this token in exchange for {toToken}.
    function fromToken() public view virtual returns (IERC7984ERC20Wrapper) {
        return _fromToken;
    }

    /// @dev Batcher to token. Users receive this token in exchange for their {fromToken} deposits.
    function toToken() public view virtual returns (IERC7984ERC20Wrapper) {
        return _toToken;
    }

    /// @dev The ongoing batch id. New deposits join this batch.
    function currentBatchId() public view virtual returns (uint256) {
        return _currentBatchId;
    }

    /// @dev The unwrap request id for a batch with id `batchId`.
    function unwrapRequestId(uint256 batchId) public view virtual returns (bytes32) {
        return _batches[batchId].unwrapRequestId;
    }

    /// @dev The total deposits made in batch with id `batchId`.
    function totalDeposits(uint256 batchId) public view virtual returns (euint64) {
        return _batches[batchId].totalDeposits;
    }

    /// @dev The deposits made by `account` in batch with id `batchId`.
    function deposits(uint256 batchId, address account) public view virtual returns (euint64) {
        return _batches[batchId].deposits[account];
    }

    /// @dev The amount of {fromToken} received from `account` that could not be joined to a batch. See {claimRefund}.
    function pendingRefund(address account) public view virtual returns (euint64) {
        return _pendingRefunds[account];
    }

    /// @dev The exchange rate set for batch with id `batchId`.
    function exchangeRate(uint256 batchId) public view virtual returns (uint64) {
        return _batches[batchId].exchangeRate;
    }

    /// @dev The number of decimals of precision for the exchange rate.
    function exchangeRateDecimals() public pure virtual returns (uint8) {
        return 6;
    }

    /// @dev Human readable description of what the batcher does.
    function routeDescription() public pure virtual returns (string memory);

    /// @dev Returns the current state of a batch. Reverts if the batch does not exist.
    function batchState(uint256 batchId) public view virtual returns (BatchState) {
        if (_batches[batchId].canceled) {
            return BatchState.Canceled;
        }
        if (exchangeRate(batchId) != 0) {
            return BatchState.Finalized;
        }
        if (unwrapRequestId(batchId) != 0) {
            return BatchState.Dispatched;
        }
        if (batchId == currentBatchId()) {
            return BatchState.Pending;
        }

        revert BatchNonexistent(batchId);
    }

    /**
     * @dev Claims `toToken` for `account`'s deposit in batch with id `batchId`. Tokens are always
     * sent to `account`, enabling third-party relayers to claim on behalf of depositors.
     *
     * IMPORTANT: This function is not protected against reentrancy. External functions built on top of it
     * must be marked `nonReentrant`, as {claim} is.
     */
    function _claim(uint256 batchId, address account) internal virtual returns (euint64) {
        _validateStateBitmap(batchId, _encodeStateBitmap(BatchState.Finalized));

        euint64 deposit = deposits(batchId, account);
        require(FHE.isInitialized(deposit), ZeroDeposits(batchId, account));

        // Overflow is not possible on mul since `type(uint64).max ** 2 < type(uint128).max`.
        // Given that the output of the entire batch must fit in uint64, individual user outputs must also fit.
        euint64 amountToSend = FHE.asEuint64(
            FHE.div(FHE.mul(FHE.asEuint128(deposit), exchangeRate(batchId)), uint128(10) ** exchangeRateDecimals())
        );
        FHE.allowTransient(amountToSend, address(toToken()));

        euint64 amountTransferred = toToken().confidentialTransfer(account, amountToSend.toExternal(), hex"");

        ebool transferSuccess = FHE.ne(amountTransferred, FHE.asEuint64(0));
        euint64 newDeposit = FHE.select(transferSuccess, FHE.asEuint64(0), deposit);

        FHE.allowThis(newDeposit);
        FHE.allow(newDeposit, account);
        _batches[batchId].deposits[account] = newDeposit;

        emit Claimed(batchId, account, amountTransferred);

        return amountTransferred;
    }

    /**
     * @dev Quits the batch with id `batchId` for `account`, returning the deposit to `recipient`.
     * This can only be called if the batch has not yet been dispatched or if the batch was canceled.
     *
     * NOTE: Developers should consider adding additional restrictions to this function if maintaining
     * confidentiality of deposits is critical to the application.
     *
     * IMPORTANT: This function is not protected against reentrancy. External functions built on top of it
     * must be marked `nonReentrant`, as {quit} is.
     */
    function _quit(uint256 batchId, address account, address recipient) internal virtual returns (euint64) {
        _validateStateBitmap(batchId, _encodeStateBitmap(BatchState.Pending) | _encodeStateBitmap(BatchState.Canceled));

        euint64 deposit = deposits(batchId, account);
        require(FHE.isInitialized(deposit), ZeroDeposits(batchId, account));

        euint64 totalDeposits_ = totalDeposits(batchId);

        FHE.allowTransient(deposit, address(fromToken()));
        euint64 sent = fromToken().confidentialTransfer(recipient, deposit.toExternal(), hex"");
        euint64 newTotalDeposits = FHE.sub(totalDeposits_, sent);
        euint64 newDeposit = FHE.sub(deposit, sent);

        FHE.allowThis(newTotalDeposits);
        FHE.allowThis(newDeposit);
        FHE.allow(newDeposit, account);
        FHE.allow(sent, account);

        _batches[batchId].totalDeposits = newTotalDeposits;
        _batches[batchId].deposits[account] = newDeposit;

        emit Quit(batchId, account, recipient, sent);

        return sent;
    }

    /**
     * @dev Claims the {pendingRefund} of `account`, sending it to `recipient`.
     *
     * IMPORTANT: This function is not protected against reentrancy. External functions built on top of it
     * must be marked `nonReentrant`, as {claimRefund} is.
     */
    function _claimRefund(address account, address recipient) internal virtual returns (euint64) {
        euint64 pendingRefund_ = pendingRefund(account);

        FHE.allowTransient(pendingRefund_, address(fromToken()));
        euint64 sent = fromToken().confidentialTransfer(recipient, pendingRefund_.toExternal(), hex"");
        euint64 newPendingRefund = FHE.sub(pendingRefund_, sent);

        FHE.allowThis(newPendingRefund);
        FHE.allow(newPendingRefund, account);
        FHE.allow(sent, account);

        _pendingRefunds[account] = newPendingRefund;

        emit RefundClaimed(account, recipient, sent);

        return sent;
    }

    /**
     * @dev Adds `amount` to the {pendingRefund} of `account`. Used to track {fromToken} received from `account`
     * that could not be joined to a batch.
     */
    function _increasePendingRefund(address account, euint64 amount) internal virtual {
        // Cannot overflow: pending refunds are held by the batcher and bounded by the {fromToken} total supply.
        euint64 newPendingRefund = FHE.add(pendingRefund(account), amount);

        FHE.allowThis(newPendingRefund);
        FHE.allow(newPendingRefund, account);

        _pendingRefunds[account] = newPendingRefund;
    }

    /**
     * @dev Joins a batch with amount `amount` on behalf of `to`. Does not do any transfers in.
     * Returns whether the join succeeded and the amount joined with (`amount` on success, 0 otherwise).
     */
    function _join(address to, euint64 amount) internal virtual returns (ebool success, euint64 joinedAmount) {
        uint256 batchId = currentBatchId();

        euint64 newTotalDeposits;
        (success, newTotalDeposits) = FHESafeMath.tryIncrease(totalDeposits(batchId), amount);
        joinedAmount = FHE.select(success, amount, FHE.asEuint64(0));
        euint64 newDeposits = FHE.add(deposits(batchId, to), joinedAmount);

        FHE.allowThis(newTotalDeposits);
        FHE.allowThis(newDeposits);
        FHE.allowThis(joinedAmount);
        FHE.allow(newDeposits, to);
        FHE.allow(joinedAmount, to);

        _batches[batchId].totalDeposits = newTotalDeposits;
        _batches[batchId].deposits[to] = newDeposits;

        emit Joined(batchId, to, joinedAmount);
    }

    /**
     * @dev Function which is executed by {dispatchBatchCallback} after validation and unwrap finalization. The parameter
     * `amount` is the plaintext amount of the `fromToken` which were unwrapped--to attain the underlying tokens received,
     * evaluate `amount * fromToken().rate()`. This function should swap the underlying {fromToken} for underlying {toToken}.
     *
     * This function returns an {ExecuteOutcome} enum indicating the new state of the batch. If the route execution is complete,
     * the balance of the underlying {toToken} is wrapped and the exchange rate is set.
     *
     * NOTE: {dispatchBatchCallback} (and in turn {_executeRoute}) can be repeatedly called until the route execution is complete.
     * If a multi-step route is necessary, intermediate steps should return `ExecuteOutcome.Partial`. Intermediate steps *must* not
     * result in underlying {toToken} being transferred to or from the batcher.
     *
     * [WARNING]
     * ====
     * This function must eventually return `ExecuteOutcome.Complete` or `ExecuteOutcome.Cancel`. Failure to do so results
     * in user deposits being locked indefinitely.
     *
     * Additionally, the following must hold:
     *
     * - `swappedAmount >= ceil(unwrapAmountCleartext / 10 ** exchangeRateDecimals()) * toToken().rate()` (the exchange rate must not be 0)
     * - `swappedAmount / toToken().rate() * 10 ** exchangeRateDecimals() / unwrapAmountCleartext <= type(uint64).max` (the exchange rate must fit in `uint64`)
     * - `swappedAmount \<= type(uint64).max * toToken().rate()` (the wrapped amount of {toToken} must fit in `uint64`)
     * - The exchange rate must pass {_validateExchangeRate}
     *
     * Where `swappedAmount` is the batcher's balance of underlying {toToken} after route execution.
     * ====
     */
    function _executeRoute(uint256 batchId, uint256 amount) internal virtual returns (ExecuteOutcome);

    /**
     * @dev Checks if the given `unwrapRequestId_` is a pending unwrap request on the {fromToken} initiated by the batcher.
     * This function returns false if the wrapper does not support this functionality. Developers should override this function
     * as necessary if not using the {ERC7984ERC20Wrapper} from this library.
     */
    function _isFromTokenPendingUnwrapRequest(bytes32 unwrapRequestId_) internal view virtual returns (bool) {
        (bool success, bytes memory res) = address(fromToken()).staticcall(
            abi.encodeCall(ERC7984ERC20Wrapper.unwrapRequester, (unwrapRequestId_))
        );
        if (success && res.length == 32 && address(bytes20(bytes32(res) << 96)) == address(this)) {
            return true;
        }

        return false;
    }

    /**
     * @dev Returns whether a batch can finalize at `exchangeRate_`. {dispatchBatchCallback} always rejects `0` and
     * calls this function only with non-zero rates. By default, any rate is valid.
     *
     * Rounding the exchange rate down to {exchangeRateDecimals} leaves less than `100 / exchangeRate_` percent of a
     * batch's {toToken} output unclaimable, where `exchangeRate_` is the raw value. For example, a raw rate of `1000`
     * (1000 {fromToken} to 1 {toToken}) loses less than 0.1%. Each claim also rounds down, losing less than one wei
     * of {toToken}. Developers can override this function to require a minimum rate.
     *
     * WARNING: {dispatchBatchCallback} reverts while the rate is rejected, so a batch whose route keeps producing
     * a rejected rate will be bricked.
     */
    function _validateExchangeRate(uint64 /* exchangeRate_ */) internal view virtual returns (bool) {
        return true;
    }

    /**
     * @dev Check that the current state of a batch matches the requirements described by the `allowedStates` bitmap.
     * This bitmap should be built using `_encodeStateBitmap`.
     *
     * If requirements are not met, reverts with a {BatchUnexpectedState} error.
     */
    function _validateStateBitmap(uint256 batchId, bytes32 allowedStates) internal view returns (BatchState) {
        BatchState currentState = batchState(batchId);
        if (_encodeStateBitmap(currentState) & allowedStates == bytes32(0)) {
            revert BatchUnexpectedState(batchId, currentState, allowedStates);
        }
        return currentState;
    }

    /// @dev Gets the current batch id and increments it.
    function _getAndIncreaseBatchId() internal virtual returns (uint256) {
        return _currentBatchId++;
    }

    /**
     * @dev Encodes a `BatchState` into a `bytes32` representation where each bit enabled corresponds to
     * the underlying position in the `BatchState` enum. For example:
     *
     * 0x000...1000
     *         ^--- Canceled
     *          ^-- Finalized
     *           ^- Dispatched
     *            ^ Pending
     */
    function _encodeStateBitmap(BatchState batchState_) internal pure returns (bytes32) {
        return bytes32(1 << uint8(batchState_));
    }
}
