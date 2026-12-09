// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.5.0) (token/ERC7984/extensions/ERC7984ERC20Wrapper.sol)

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
 * WARNING: This wrapper assumes that all minting activity will succeed. Any overrides to the {_mint} or
 * {_update} functions must ensure they do not cause wrapping to fail silently. This extension should not be
 * combined with {ERC7984Hooked} modules that may silently fail such as {ERC7984BalanceCapHookModule} and
 * {ERC7984HolderCapHookModule}.
 */
abstract contract ERC7984ERC20Wrapper is ERC7984, IERC7984ERC20Wrapper, IERC1363Receiver {
    struct UnwrapRequest {
        address recipient;
        bytes12 metadata;
    }

    IERC20 private immutable _underlying;
    uint8 private immutable _decimals;
    uint256 private immutable _rate;

    mapping(bytes32 unwrapRequestId => UnwrapRequest unwrapRequest) private _unwrapRequests;

    /**
     * @dev Per-holder amount that was paid for (i.e. the underlying was pulled into the wrapper) but that {_mint}
     * did not actually mint because doing so would have exceeded the {maxTotalSupply}. These amounts are not reflected
     * in {confidentialBalanceOf} (they can be read with {unmintedAmountOf}) but remain redeemable by the holder through
     * {unwrap}, which consumes them before burning any confidential balance. See {_mintOrIncreaseUnmintedAmount} and
     * {_burnOrDecreaseUnmintedAmount} for details.
     *
     * NOTE: With the default {_checkConfidentialTotalSupply}, wrapping reverts on overflow, so no unminted amount is
     * ever recorded. This bookkeeping only becomes relevant for derived contracts whose overflow handling lets {_mint}
     * silently cap the minted amount instead of reverting.
     */
    mapping(address holder => euint64 amount) private _unmintedAmounts;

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
        _wrap(operator, to, amount);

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
     * Returns the amount of wrapped token sent.
     */
    function wrap(address to, uint256 amount) public virtual override returns (euint64) {
        SafeERC20.safeTransferFrom(IERC20(underlying()), msg.sender, address(this), amount - (amount % rate()));

        euint64 wrappedAmount = _wrap(msg.sender, to, amount);
        if (to != msg.sender) {
            FHE.allowTransient(wrappedAmount, msg.sender);
        }

        return wrappedAmount;
    }

    /// @dev Unwrap without passing an input proof. See {unwrap-address-address-bytes32-bytes} for more details.
    function unwrap(address from, address to, euint64 amount) public virtual returns (bytes32) {
        require(FHE.isAllowed(amount, msg.sender), ERC7984UnauthorizedUseOfEncryptedAmount(amount, msg.sender));
        require(msg.sender == from || isOperator(from, msg.sender), ERC7984UnauthorizedSpender(from, msg.sender));
        return _unwrap(msg.sender, from, to, amount, bytes12(0));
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
        require(msg.sender == from || isOperator(from, msg.sender), ERC7984UnauthorizedSpender(from, msg.sender));
        return _unwrap(msg.sender, from, to, FHE.fromExternal(encryptedAmount, inputProof), bytes12(0));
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
     * @dev Returns the encrypted amount that `holder` paid for but that was not minted because {_update} capped the
     * confidential total supply. This amount is redeemable through {unwrap}. See {_unmintedAmounts}.
     *
     * NOTE: Returns an uninitialized handle (decrypting to 0) for a `holder` that never had an unminted amount recorded.
     */
    function unmintedAmountOf(address holder) public view virtual returns (euint64) {
        return _unmintedAmounts[holder];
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

    /**
     * @dev Mints up to `amount` confidential tokens to `to` and records any shortfall as an unminted amount. Returns
     * the amount actually minted.
     *
     * When {_mint} caps the minted amount (because minting the full `amount` would exceed {maxTotalSupply}), the
     * difference is added to the unminted balance of `to`, so the underlying tokens already pulled into the wrapper
     * remain redeemable through {unwrap}. See {_unmintedAmounts}.
     */
    function _mintOrIncreaseUnmintedAmount(
        address operator,
        address to,
        euint64 amount
    ) internal virtual returns (euint64) {
        // mint
        euint64 mintedAmount = _mint(operator, to, amount, bytes32(0));

        // missing
        euint64 missingAmount = FHE.sub(amount, mintedAmount);

        // update unminted amount
        euint64 current = _unmintedAmounts[to];
        euint64 newUnmintedAmount = FHE.add(current, missingAmount);
        _unmintedAmounts[to] = newUnmintedAmount;
        FHE.allowThis(newUnmintedAmount);
        FHE.allow(newUnmintedAmount, to);

        return mintedAmount;
    }

    /**
     * @dev Redeems up to `amount` from `from`, consuming the unminted balance first and burning the remainder from the
     * confidential balance. Returns the total amount redeemed (consumed plus burned).
     *
     * Consuming the unminted balance first ensures the underlying tokens that were pulled in but never minted (see
     * {_unmintedAmounts}) are released before any confidential balance is burned.
     */
    function _burnOrDecreaseUnmintedAmount(
        address operator,
        address from,
        euint64 amount
    ) internal virtual returns (euint64) {
        euint64 current = _unmintedAmounts[from];
        euint64 consumedAmount = FHE.min(current, amount);
        euint64 newUnmintedAmount = FHE.sub(current, consumedAmount);
        _unmintedAmounts[from] = newUnmintedAmount;
        FHE.allowThis(newUnmintedAmount);
        FHE.allow(newUnmintedAmount, from);

        euint64 burnedAmount = _burn(operator, from, FHE.sub(amount, consumedAmount), bytes32(0));
        return FHE.add(consumedAmount, burnedAmount);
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
     * wrap (`msg.sender` for {wrap}, the ERC-1363 `operator` for {onTransferReceived}).
     */
    function _wrap(address operator, address to, uint256 amount) internal virtual returns (euint64) {
        euint64 wrappedAmountSent = _mintOrIncreaseUnmintedAmount(
            operator,
            to,
            FHE.asEuint64(SafeCast.toUint64(amount / rate()))
        );
        emit Wrap(to, amount - (amount % rate()), wrappedAmountSent);

        return wrappedAmountSent;
    }

    /**
     * @dev Internal logic for handling the creation of unwrap requests. Returns the unwrap request id.
     * `operator` is the account that initiated the unwrap (`msg.sender` for {unwrap}).
     *
     * WARNING: This function does not check that `operator` is authorized to move funds of `from`. Callers are
     * responsible for that check (see {unwrap}).
     */
    function _unwrap(
        address operator,
        address from,
        address to,
        euint64 amount,
        bytes12 unwrapMetadata
    ) internal virtual returns (bytes32) {
        require(to != address(0), ERC7984InvalidReceiver(to));

        // Consume from unminted amounts first, then burn the rest, and see how much we actually got
        euint64 unwrapAmount_ = _burnOrDecreaseUnmintedAmount(operator, from, amount);
        FHE.makePubliclyDecryptable(unwrapAmount_);

        assert(unwrapRequester(euint64.unwrap(unwrapAmount_)) == address(0));

        // WARNING: Directly using the cipher-text as the unwrap request id assumes that
        // cipher-texts are unique--this holds here but is not always true. Be cautious when assuming
        // cipher-text uniqueness.
        bytes32 unwrapRequestId = euint64.unwrap(unwrapAmount_);
        _unwrapRequests[unwrapRequestId] = UnwrapRequest({recipient: to, metadata: unwrapMetadata});

        emit UnwrapRequested(to, unwrapRequestId, unwrapAmount_);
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
