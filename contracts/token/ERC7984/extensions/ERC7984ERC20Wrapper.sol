// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.6.0-rc.0) (token/ERC7984/extensions/ERC7984ERC20Wrapper.sol)

pragma solidity ^0.8.26;

import {FHE, externalEuint64, euint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC1363Receiver} from "@openzeppelin/contracts/interfaces/IERC1363Receiver.sol";
import {IERC20} from "@openzeppelin/contracts/interfaces/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/interfaces/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IERC7984} from "../../../interfaces/IERC7984.sol";
import {IERC7984ERC20Wrapper} from "../../../interfaces/IERC7984ERC20Wrapper.sol";
import {ERC7984} from "./../ERC7984.sol";

/**
 * @dev A wrapper contract built on top of {ERC7984} that allows wrapping an `ERC20` token
 * into an `ERC7984` token. The wrapper contract implements the `IERC1363Receiver` interface
 * which allows users to transfer `ERC1363` tokens directly to the wrapper with a callback to wrap the tokens.
 *
 * WARNING: Minting assumes the full amount of the underlying token transfer has been received, hence some non-standard
 * tokens such as fee-on-transfer or other deflationary-type tokens are not supported by this wrapper.
 *
 * NOTE: Minting can fail silently, for example when an {ERC7984Hooked} module such as {ERC7984BalanceCapHookModule}
 * or {ERC7984HolderCapHookModule} rejects it. Without such modules or overrides of {_update} or
 * {_checkConfidentialTotalSupply}, it cannot: a total supply overflow reverts. Any amount that is not minted when
 * wrapping is credited to the sender of the underlying tokens as a {pendingRefund}, which can be redeemed for the
 * underlying tokens with {claimRefund}.
 *
 * WARNING: Contracts that wrap, either through {wrap} or an `ERC1363` transfer, may only assume that minting never
 * fails silently after analyzing the wrapper they use (its hooks, modules and overrides). Contracts that accept
 * arbitrary wrappers must state this assumption as a requirement on the wrappers they are used with. Otherwise,
 * they must handle failed mints
 */
abstract contract ERC7984ERC20Wrapper is ERC7984, IERC7984ERC20Wrapper, IERC1363Receiver {
    using FHE for *;

    struct UnwrapRequest {
        address recipient;
        bytes12 metadata;
    }

    IERC20 private immutable _underlying;
    uint8 private immutable _decimals;
    uint256 private immutable _rate;

    mapping(bytes32 unwrapRequestId => UnwrapRequest unwrapRequest) private _unwrapRequests;
    mapping(address account => euint64 amount) private _pendingRefunds;

    /// @dev Emitted when `account` claims its pending refund of `amount` wrapped tokens, to be sent to `recipient` as
    /// `amount * rate()` underlying tokens.
    event RefundClaimed(address indexed account, address indexed recipient, euint64 amount);

    error InvalidUnwrapRequest(bytes32 unwrapRequestId);
    error ERC7984TotalSupplyOverflow();
    error ERC7984InvalidTransferReceivedData();

    constructor(IERC20 underlying_) {
        _underlying = underlying_;

        uint8 tokenDecimals = _tryGetAssetDecimals(underlying_);
        uint8 maxDecimals = _maxDecimals();
        if (tokenDecimals > maxDecimals) {
            _decimals = maxDecimals;
            _rate = 10 ** (tokenDecimals - maxDecimals);
        } else {
            _decimals = tokenDecimals;
            _rate = 1;
        }
    }

    /**
     * @dev `ERC1363` callback function which wraps tokens to the address resolved by
     * {_getOnTransferReceivedWrapRecipient}. This function refunds any excess tokens sent beyond the nearest
     * multiple of {rate} to `from`. See {wrap} for more details on wrapping tokens.
     *
     * Any amount that is not minted is added to the {pendingRefund} of `from` (the account that sent the underlying
     * tokens).
     */
    function onTransferReceived(
        address operator,
        address from,
        uint256 amount,
        bytes calldata data
    ) public virtual returns (bytes4) {
        // check caller is the token contract
        require(underlying() == msg.sender, ERC7984UnauthorizedCaller(msg.sender));

        // mint confidential token
        address to = _getOnTransferReceivedWrapRecipient(operator, from, data);
        _wrap(operator, from, to, amount);

        // transfer excess back to the sender
        uint256 excess = amount % rate();
        if (excess > 0) SafeERC20.safeTransfer(IERC20(underlying()), from, excess);

        // return magic value
        return IERC1363Receiver.onTransferReceived.selector;
    }

    /**
     * @dev See {IERC7984ERC20Wrapper-wrap}. Tokens are exchanged at a fixed rate specified by {rate} such that
     * `amount / rate()` confidential tokens are sent. The amount transferred in is rounded down to the nearest
     * multiple of {rate}.
     *
     * Returns the amount of wrapped token sent. Any amount that is not minted is added to the {pendingRefund} of the
     * caller.
     */
    function wrap(address to, uint256 amount) public virtual override returns (euint64) {
        SafeERC20.safeTransferFrom(IERC20(underlying()), msg.sender, address(this), amount - (amount % rate()));

        euint64 wrappedAmount = _wrap(msg.sender, msg.sender, to, amount);
        if (to != msg.sender) {
            FHE.allowTransient(wrappedAmount, msg.sender);
        }

        return wrappedAmount;
    }

    /**
     * @dev See {IERC7984ERC20Wrapper-unwrap}. `amount * rate()` underlying tokens are sent to `to`.
     *
     * NOTE: The unwrap request created by this function must be finalized by calling {finalizeUnwrap}.
     */
    function unwrap(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof
    ) public virtual returns (bytes32) {
        return _unwrap(msg.sender, from, to, FHE.fromExternal(encryptedAmount, inputProof), bytes12(0));
    }

    /**
     * @dev Claims the caller's {pendingRefund} in full by creating an unwrap request for it, which sends the refunded
     * underlying tokens to `recipient`. Returns the unwrap request id. See {_claimRefund}.
     *
     * NOTE: The unwrap request created by this function must be finalized by calling {finalizeUnwrap}.
     */
    function claimRefund(address recipient) public virtual returns (bytes32) {
        return _claimRefund(msg.sender, recipient);
    }

    /// @inheritdoc IERC7984ERC20Wrapper
    function finalizeUnwrap(
        bytes32 unwrapRequestId,
        uint64 unwrapAmountCleartext,
        bytes calldata decryptionProof
    ) public virtual {
        address to = unwrapRequester(unwrapRequestId);
        require(to != address(0), InvalidUnwrapRequest(unwrapRequestId));

        euint64 unwrapAmount_ = unwrapAmount(unwrapRequestId);
        delete _unwrapRequests[unwrapRequestId];

        bytes32[] memory handles = new bytes32[](1);
        handles[0] = euint64.unwrap(unwrapAmount_);

        bytes memory cleartexts = abi.encode(unwrapAmountCleartext);

        FHE.checkSignatures(handles, cleartexts, decryptionProof);

        SafeERC20.safeTransfer(IERC20(underlying()), to, unwrapAmountCleartext * rate());

        emit UnwrapFinalized(to, unwrapRequestId, unwrapAmount_, unwrapAmountCleartext);
    }

    /// @inheritdoc ERC7984
    function decimals() public view virtual override(IERC7984, ERC7984) returns (uint8) {
        return _decimals;
    }

    /// @inheritdoc IERC7984ERC20Wrapper
    function rate() public view virtual returns (uint256) {
        return _rate;
    }

    /// @inheritdoc IERC7984ERC20Wrapper
    function underlying() public view virtual override returns (address) {
        return address(_underlying);
    }

    /// @inheritdoc IERC7984ERC20Wrapper
    function unwrapAmount(bytes32 unwrapRequestId) public view virtual returns (euint64) {
        return euint64.wrap(unwrapRequestId);
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view virtual override(IERC165, ERC7984) returns (bool) {
        return
            interfaceId == type(IERC7984ERC20Wrapper).interfaceId ||
            interfaceId == type(IERC1363Receiver).interfaceId ||
            super.supportsInterface(interfaceId);
    }

    /**
     * @dev Returns the underlying balance divided by the {rate}, a value greater or equal to the actual
     * {confidentialTotalSupply}.
     *
     * NOTE: The return value of this function can be inflated by directly sending underlying tokens to the wrapper contract.
     * Reductions will lag compared to {confidentialTotalSupply} since it is updated on {unwrap} while this function updates
     * on {finalizeUnwrap}.
     */
    function inferredTotalSupply() public view virtual returns (uint256) {
        return IERC20(underlying()).balanceOf(address(this)) / rate();
    }

    /// @dev Returns the maximum total supply of wrapped tokens supported by the encrypted datatype.
    function maxTotalSupply() public view virtual returns (uint256) {
        return type(uint64).max;
    }

    /**
     * @dev Gets the address that will receive the ERC-20 tokens associated with a pending unwrap request identified by
     * `unwrapRequestId`. Returns `address(0)` if there is no pending unwrap request with id `unwrapRequestId`.
     */
    function unwrapRequester(bytes32 unwrapRequestId) public view virtual returns (address) {
        return _unwrapRequests[unwrapRequestId].recipient;
    }

    /**
     * @dev The amount `account` paid for that was not minted because {_mint} failed, denominated in this token.
     * Claiming it with {claimRefund} sends `pendingRefund(account) * rate()` underlying tokens. This amount is not
     * reflected in {confidentialBalanceOf}. See {_wrap}.
     */
    function pendingRefund(address account) public view virtual returns (euint64) {
        return _pendingRefunds[account];
    }

    /**
     * @dev This function must revert if the new {confidentialTotalSupply} is invalid (overflow occurred).
     *
     * NOTE: Overflow can be detected here since the wrapper holdings are non-confidential. In other cases, it may be impossible
     * to infer total supply overflow synchronously. This function may revert even if the {confidentialTotalSupply} did
     * not overflow.
     */
    function _checkConfidentialTotalSupply() internal virtual {
        if (inferredTotalSupply() > maxTotalSupply()) {
            revert ERC7984TotalSupplyOverflow();
        }
    }

    /// @inheritdoc ERC7984
    function _update(
        address operator,
        address from,
        address to,
        euint64 amount,
        bytes32 memo
    ) internal virtual override returns (euint64) {
        if (from == address(0)) {
            _checkConfidentialTotalSupply();
        }
        return super._update(operator, from, to, amount, memo);
    }

    /**
     * @dev Resolves the wrap recipient from an ERC-1363 `onTransferReceived` callback.
     *
     * Default encoding:
     *
     * * empty `data`: wrap to `from`
     * * exactly 20 bytes: wrap to the recipient encoded in `data`
     * * otherwise: revert with {ERC7984InvalidTransferReceivedData}
     */
    function _getOnTransferReceivedWrapRecipient(
        address /*operator*/,
        address from,
        bytes calldata data
    ) internal view virtual returns (address) {
        uint256 length = data.length;
        if (length == 0) {
            return from;
        }
        if (length == 20) {
            return address(bytes20(data));
        }
        revert ERC7984InvalidTransferReceivedData();
    }

    /**
     * @dev Internal logic for handling wrapping of tokens. Sourcing of the underlying token must be handled by the caller.
     * The `amount` parameter is the amount of underlying tokens to wrap. `operator` is the account that initiated the
     * wrap (`msg.sender` for {wrap}, the ERC-1363 `operator` for {onTransferReceived}) and `from` is the account that
     * sent the underlying tokens (`msg.sender` for {wrap}, the ERC-1363 `from` for {onTransferReceived}).
     *
     * Any amount that {_mint} fails to mint to `to` is added to the {pendingRefund} of `from`, so the underlying tokens
     * already pulled into the wrapper remain redeemable through {claimRefund}.
     */
    function _wrap(address operator, address from, address to, uint256 amount) internal virtual returns (euint64) {
        euint64 amountToMint = FHE.asEuint64(SafeCast.toUint64(amount / rate()));
        euint64 wrappedAmountSent = _mint(operator, to, amountToMint, bytes32(0));

        // credit what could not be minted to the sender of the underlying tokens.
        // Cannot overflow: {_checkConfidentialTotalSupply} reverts in cleartext once the underlying held by the
        // wrapper (pending refunds included) exceeds {maxTotalSupply}. Overrides that relax that check must handle
        // overflow here.
        euint64 pendigRefundFrom = pendingRefund(from);
        euint64 additionalRefundFrom = amountToMint.sub(wrappedAmountSent);
        _pendingRefunds[from] = (
            pendigRefundFrom.isInitialized() ? pendigRefundFrom.add(additionalRefundFrom) : additionalRefundFrom
        ).allowThis().allow(from);

        emit Wrap(to, amount - (amount % rate()), wrappedAmountSent);

        return wrappedAmountSent;
    }

    /**
     * @dev Internal logic for handling the creation of unwrap requests. Returns the unwrap request id.
     * `operator` is the account that initiated the unwrap (`msg.sender` for {unwrap}). It must be `from` or one of its
     * operators, and the amount it unwraps on behalf of `from` is taken out of its operator allowance.
     */
    function _unwrap(
        address operator,
        address from,
        address to,
        euint64 amount,
        bytes12 unwrapMetadata
    ) internal virtual returns (bytes32) {
        // try to burn on behalf of `from`, see how much we actually got
        euint64 unwrapAmount_ = _burn(operator, from, amount, bytes32(0));

        return _createUnwrapRequest(to, unwrapAmount_, unwrapMetadata);
    }

    /**
     * @dev Claims the full {pendingRefund} of `account` by creating an unwrap request for it, which sends the refunded
     * underlying tokens to `recipient`. Returns the unwrap request id.
     *
     * NOTE: If `account` has no pending refund recorded (it has not sent underlying tokens to wrap since its last
     * claim), the request is created for a trivially encrypted zero. That handle is the same for every such claim in a
     * block, and so is the unwrap request id derived from it: only the first such claim in a block succeeds, later
     * ones revert.
     */
    function _claimRefund(address account, address recipient) internal virtual returns (bytes32) {
        euint64 refund = pendingRefund(account);
        // the uninitialized handle cannot be decrypted, so it cannot back an unwrap request
        if (!FHE.isInitialized(refund)) refund = FHE.asEuint64(0);
        _pendingRefunds[account] = euint64.wrap(0);

        bytes32 unwrapRequestId = _createUnwrapRequest(recipient, refund, bytes12(0));
        emit RefundClaimed(account, recipient, refund);

        return unwrapRequestId;
    }

    /**
     * @dev Creates an unwrap request for `amount`, which sends `amount * rate()` underlying tokens to `to` once
     * finalized with {finalizeUnwrap}. Returns the unwrap request id. The caller must have taken `amount` out of
     * the confidential supply or out of a {pendingRefund}.
     */
    function _createUnwrapRequest(
        address to,
        euint64 amount,
        bytes12 unwrapMetadata
    ) internal virtual returns (bytes32) {
        require(to != address(0), ERC7984InvalidReceiver(to));

        FHE.makePubliclyDecryptable(amount);

        assert(unwrapRequester(euint64.unwrap(amount)) == address(0));

        // WARNING: Directly using the cipher-text as the unwrap request id assumes that
        // cipher-texts are unique--this holds here but is not always true. Be cautious when assuming
        // cipher-text uniqueness.
        bytes32 unwrapRequestId = euint64.unwrap(amount);
        _unwrapRequests[unwrapRequestId] = UnwrapRequest({recipient: to, metadata: unwrapMetadata});

        emit UnwrapRequested(to, unwrapRequestId, amount);
        return unwrapRequestId;
    }

    /// @dev Returns the metadata associated with a pending unwrap request identified by `unwrapRequestId`.
    function _unwrapRequestMetadata(bytes32 unwrapRequestId) internal view virtual returns (bytes12) {
        return _unwrapRequests[unwrapRequestId].metadata;
    }

    /**
     * @dev Returns the default number of decimals of the underlying ERC-20 token that is being wrapped.
     * Used as a default fallback when {_tryGetAssetDecimals} fails to fetch decimals of the underlying
     * ERC-20 token.
     */
    function _fallbackUnderlyingDecimals() internal pure virtual returns (uint8) {
        return 18;
    }

    /**
     * @dev Returns the maximum number that will be used for {decimals} by the wrapper.
     */
    function _maxDecimals() internal pure virtual returns (uint8) {
        return 6;
    }

    function _tryGetAssetDecimals(IERC20 asset_) private view returns (uint8 assetDecimals) {
        (bool success, bytes memory encodedDecimals) = address(asset_).staticcall(
            abi.encodeCall(IERC20Metadata.decimals, ())
        );
        if (success && encodedDecimals.length == 32) {
            return abi.decode(encodedDecimals, (uint8));
        }
        return _fallbackUnderlyingDecimals();
    }
}
