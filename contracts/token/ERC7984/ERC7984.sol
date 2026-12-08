// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.5.0) (token/ERC7984/ERC7984.sol)
pragma solidity ^0.8.26;

import {FHE, externalEuint64, ebool, euint64} from "@fhevm/solidity/lib/FHE.sol";
import {ERC165} from "@openzeppelin/contracts/utils/introspection/ERC165.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC7984} from "./../../interfaces/IERC7984.sol";
import {FHESafeMath} from "./../../utils/FHESafeMath.sol";
import {ERC7984Utils} from "./utils/ERC7984Utils.sol";

/**
 * @dev Reference implementation for {IERC7984}.
 *
 * This contract implements a fungible token where balances and transfers are encrypted using the Zama fhEVM,
 * providing confidentiality to users. Token amounts are stored as encrypted, unsigned integers (`euint64`)
 * that can only be decrypted by authorized parties.
 *
 * Key features:
 *
 * - All balances are encrypted
 * - Transfers happen without revealing amounts
 * - Support for operators (delegated transfer capabilities with time bounds)
 * - Transfer and call pattern
 * - Safe overflow/underflow handling for FHE operations
 */
abstract contract ERC7984 is IERC7984, ERC165 {
    /**
     * @dev Operator approval of a holder. `until` and `limited` share a slot, and `limit` is only read when `limited`
     * is set.
     *
     * NOTE: The flag is `limited` rather than `unlimited` so that a zero value means "unlimited". Operator records
     * written before limits were introduced only store `until` in this same slot, leaving the flag cleared, so they
     * keep their original meaning of an unlimited operator.
     */
    struct OperatorDetails {
        uint48 until;
        bool limited;
        euint64 limit;
    }

    /// @dev Limit handle that marks an operator as unlimited, as `setOperator` input and as reported by `isOperator`.
    bytes32 private constant UNLIMITED_OPERATOR = ~bytes32(0);

    mapping(address holder => euint64) private _balances;
    mapping(address holder => mapping(address spender => OperatorDetails)) private _operators;
    euint64 private _totalSupply;
    string private _name;
    string private _symbol;

    /// @dev Emitted when an encrypted amount `encryptedAmount` is requested for disclosure by `requester`.
    event AmountDiscloseRequested(euint64 indexed encryptedAmount, address indexed requester);

    /// @dev The given receiver `receiver` is invalid for transfers.
    error ERC7984InvalidReceiver(address receiver);

    /// @dev The given sender `sender` is invalid for transfers.
    error ERC7984InvalidSender(address sender);

    /// @dev The given holder `holder` is not authorized to spend on behalf of `spender`.
    error ERC7984UnauthorizedSpender(address holder, address spender);

    /// @dev The given operator `operator` is invalid.
    error ERC7984InvalidOperator(address operator);

    /**
     * @dev The caller `user` does not have access to the encrypted amount `amount`.
     *
     * NOTE: Try using the equivalent transfer function with an input proof.
     */
    error ERC7984UnauthorizedUseOfEncryptedAmount(euint64 amount, address user);

    /// @dev The given caller `caller` is not authorized for the current operation.
    error ERC7984UnauthorizedCaller(address caller);

    constructor(string memory name_, string memory symbol_) {
        _name = name_;
        _symbol = symbol_;
    }

    /// @inheritdoc ERC165
    function supportsInterface(bytes4 interfaceId) public view virtual override(IERC165, ERC165) returns (bool) {
        return interfaceId == type(IERC7984).interfaceId || super.supportsInterface(interfaceId);
    }

    /// @inheritdoc IERC7984
    function name() public view virtual returns (string memory) {
        return _name;
    }

    /// @inheritdoc IERC7984
    function symbol() public view virtual returns (string memory) {
        return _symbol;
    }

    /// @inheritdoc IERC7984
    function decimals() public view virtual returns (uint8) {
        return 6;
    }

    /// @inheritdoc IERC7984
    function confidentialTotalSupply() public view virtual returns (euint64) {
        return _totalSupply;
    }

    /// @inheritdoc IERC7984
    function confidentialBalanceOf(address account) public view virtual returns (euint64) {
        return _balances[account];
    }

    /// @inheritdoc IERC7984
    function isOperator(address holder, address spender) public view virtual returns (bool success, euint64 limit) {
        if (holder == spender) {
            return (true, euint64.wrap(UNLIMITED_OPERATOR));
        } else {
            OperatorDetails storage details = _operators[holder][spender];
            (uint48 until, bool limited) = (details.until, details.limited);
            if (until < block.timestamp) {
                return (false, euint64.wrap(0));
            } else {
                return (true, limited ? details.limit : euint64.wrap(UNLIMITED_OPERATOR));
            }
        }
    }

    /**
     * @dev See {IERC7984-setOperator}. Operators are given ACL allowance (ability to decrypt) for the transferred amount
     * of transfers they initiate.
     */
    function setOperator(
        address operator,
        uint48 until,
        externalEuint64 limit,
        bytes calldata inputProof
    ) public virtual {
        _setOperator(
            msg.sender,
            operator,
            until,
            externalEuint64.unwrap(limit) == UNLIMITED_OPERATOR
                ? euint64.wrap(UNLIMITED_OPERATOR)
                : FHE.fromExternal(limit, inputProof)
        );
    }

    /// @inheritdoc IERC7984
    function confidentialTransfer(
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof
    ) public returns (euint64) {
        return confidentialTransfer(to, encryptedAmount, inputProof, bytes32(0));
    }

    /// @inheritdoc IERC7984
    function confidentialTransfer(
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes32 memo
    ) public virtual returns (euint64) {
        return _transfer(msg.sender, msg.sender, to, FHE.fromExternal(encryptedAmount, inputProof), memo);
    }

    /// @inheritdoc IERC7984
    function confidentialTransferFrom(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof
    ) public returns (euint64) {
        return confidentialTransferFrom(from, to, encryptedAmount, inputProof, bytes32(0));
    }

    /// @inheritdoc IERC7984
    function confidentialTransferFrom(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes32 memo
    ) public virtual returns (euint64) {
        (bool limited, euint64 consumed) = _preConsumeOperatorAllowance(
            from,
            msg.sender,
            FHE.fromExternal(encryptedAmount, inputProof)
        );
        euint64 transferred = _transfer(msg.sender, from, to, consumed, memo);
        _postConsumeOperatorAllowance(from, msg.sender, limited, consumed, transferred);
        return transferred;
    }

    /// @inheritdoc IERC7984
    function confidentialTransferAndCall(
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes calldata data
    ) public returns (euint64) {
        return confidentialTransferAndCall(to, encryptedAmount, inputProof, data, bytes32(0));
    }

    /// @inheritdoc IERC7984
    function confidentialTransferAndCall(
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes calldata data,
        bytes32 memo
    ) public virtual returns (euint64) {
        return _transferAndCall(msg.sender, msg.sender, to, FHE.fromExternal(encryptedAmount, inputProof), data, memo);
    }

    /// @inheritdoc IERC7984
    function confidentialTransferFromAndCall(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes calldata data
    ) public returns (euint64) {
        return confidentialTransferFromAndCall(from, to, encryptedAmount, inputProof, data, bytes32(0));
    }

    /// @inheritdoc IERC7984
    function confidentialTransferFromAndCall(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes calldata data,
        bytes32 memo
    ) public virtual returns (euint64) {
        (bool limited, euint64 consumed) = _preConsumeOperatorAllowance(
            from,
            msg.sender,
            FHE.fromExternal(encryptedAmount, inputProof)
        );
        euint64 transferred = _transfer(msg.sender, from, to, consumed, memo);
        _postConsumeOperatorAllowance(from, msg.sender, limited, consumed, transferred);
        ERC7984Utils.checkOnTransferReceived(msg.sender, from, to, transferred, data);
        FHE.allowTransient(transferred, msg.sender);
        return transferred;
    }

    /**
     * @dev Starts the process to disclose an encrypted amount `encryptedAmount` publicly by making it
     * publicly decryptable. Emits the {AmountDiscloseRequested} event.
     *
     * NOTE: Both `msg.sender` and `address(this)` must have permission to access the encrypted amount
     * `encryptedAmount` to request disclosure of the encrypted amount `encryptedAmount`.
     */
    function requestDiscloseEncryptedAmount(euint64 encryptedAmount) public virtual {
        require(
            FHE.isAllowed(encryptedAmount, msg.sender),
            ERC7984UnauthorizedUseOfEncryptedAmount(encryptedAmount, msg.sender)
        );

        FHE.makePubliclyDecryptable(encryptedAmount);
        emit AmountDiscloseRequested(encryptedAmount, msg.sender);
    }

    /**
     * @dev Publicly discloses an encrypted value with a given decryption proof. Emits the {AmountDisclosed} event.
     *
     * NOTE: May not be tied to a prior request via {requestDiscloseEncryptedAmount}.
     */
    function discloseEncryptedAmount(
        euint64 encryptedAmount,
        uint64 cleartextAmount,
        bytes calldata decryptionProof
    ) public virtual {
        bytes32[] memory handles = new bytes32[](1);
        handles[0] = euint64.unwrap(encryptedAmount);

        bytes memory cleartextMemory = abi.encode(cleartextAmount);

        FHE.checkSignatures(handles, cleartextMemory, decryptionProof);
        emit AmountDisclosed(encryptedAmount, cleartextAmount);
    }

    /**
     * @dev Registers `operator` as an operator of `holder` until `until`, with an encrypted spending allowance.
     *
     * A `limit` of `~bytes32(0)` means the operator is unlimited. That sentinel is not a real handle and cannot be
     * granted through the ACL, so the allowances are only set for an actual limit. Limited operators are flagged
     * next to `until` in storage, so checking an unlimited operator does not load the limit.
     *
     * NOTE: A holder is always an operator of itself and has unrestricted access to its own tokens. That cannot be
     * changed, therefore setting `holder` as its own operator reverts.
     */
    function _setOperator(address holder, address operator, uint48 until, euint64 limit) internal virtual {
        require(holder != operator && operator != address(0), ERC7984InvalidOperator(operator));
        bool limited = euint64.unwrap(limit) != UNLIMITED_OPERATOR;
        _operators[holder][operator] = OperatorDetails({
            until: until,
            limited: limited,
            limit: limited ? limit : euint64.wrap(0)
        });
        if (limited) {
            FHE.allowThis(limit);
            FHE.allow(limit, holder);
            FHE.allow(limit, operator);
        }
        emit OperatorSet(holder, operator, until, limit);
    }

    /**
     * @dev First half of an operator spend, to run before the tokens move. Checks that `operator` may spend on behalf
     * of `holder` and takes `amount` out of its allowance. Returns whether the operator is `limited`, as reported by
     * {isOperator}, and the amount `consumed` the operator may move: `amount` if it fits in the remaining allowance (or
     * the operator is unlimited), otherwise zero.
     *
     * The allowance is reduced in storage before the tokens move, so that a spend reentering from an external call
     * made during the move (e.g. an {ERC7984Hooked} module) sees what is left and cannot use the same allowance twice.
     *
     * IMPORTANT: The reduced allowance is not granted to anyone. This function must therefore always be followed by
     * {_postConsumeOperatorAllowance} in the same call, with the returned values and the amount actually moved, and
     * before any receiver callback. That second step stores the final allowance and grants persistent access to it.
     */
    function _preConsumeOperatorAllowance(
        address holder,
        address operator,
        euint64 amount
    ) internal virtual returns (bool limited, euint64 consumed) {
        (bool success, euint64 limit) = isOperator(holder, operator);
        require(success, ERC7984UnauthorizedSpender(holder, operator));

        if (euint64.unwrap(limit) == UNLIMITED_OPERATOR) {
            return (false, amount);
        } else {
            consumed = FHE.select(FHE.le(amount, limit), amount, FHE.asEuint64(0));
            euint64 newLimit = FHE.sub(limit, consumed);
            _operators[holder][operator].limit = newLimit;
            return (true, consumed);
        }
    }

    /**
     * @dev Second half of an operator spend, to run after the tokens move and before any receiver callback, so that a
     * reentrant spend from the callback sees the final allowance. `limited` and `consumed` are the values
     * returned by {_preConsumeOperatorAllowance}, and `transferred` the amount actually moved. Gives back to the
     * allowance of `operator` the part that was not moved, i.e. `consumed - transferred`. This happens when the holder
     * balance is too low or when an extension blocks the transfer.
     *
     * The allowance is read again from storage, so that the leftovers of a spend that reentered during the move are
     * preserved. This is the
     * only place the allowance gets its ACL permissions. Does nothing when `limited` is false, so that unlimited
     * operators (as reported by {isOperator}, including any override of it) don't pay for it.
     */
    function _postConsumeOperatorAllowance(
        address holder,
        address operator,
        bool limited,
        euint64 consumed,
        euint64 transferred
    ) internal virtual {
        if (limited) {
            OperatorDetails storage details = _operators[holder][operator];
            euint64 newLimit = FHE.add(details.limit, FHE.sub(consumed, transferred));
            details.limit = newLimit;
            FHE.allowThis(newLimit);
            FHE.allow(newLimit, holder);
            FHE.allow(newLimit, operator);
        }
    }

    /**
     * @dev Mints `amount` to `to`. `operator` is the account that initiated the mint (e.g. `msg.sender`, or the signer
     * of an authorization) and is forwarded to {_update}.
     */
    function _mint(address operator, address to, euint64 amount, bytes32 memo) internal returns (euint64 transferred) {
        require(to != address(0), ERC7984InvalidReceiver(address(0)));
        return _update(operator, address(0), to, amount, memo);
    }

    /**
     * @dev Burns `amount` from `from`. `operator` is the account that initiated the burn and is forwarded to
     * {_update}.
     */
    function _burn(
        address operator,
        address from,
        euint64 amount,
        bytes32 memo
    ) internal returns (euint64 transferred) {
        require(from != address(0), ERC7984InvalidSender(address(0)));
        return _update(operator, from, address(0), amount, memo);
    }

    /**
     * @dev Transfers `amount` from `from` to `to`. `operator` is the account that initiated the transfer and is
     * forwarded to {_update}.
     *
     * NOTE: This function does not check that `operator` is authorized to move funds of `from`. Callers are
     * responsible for that check (see {confidentialTransferFrom-address-address-externalEuint64-bytes-bytes32}).
     */
    function _transfer(
        address operator,
        address from,
        address to,
        euint64 amount,
        bytes32 memo
    ) internal returns (euint64 transferred) {
        require(from != address(0), ERC7984InvalidSender(address(0)));
        require(to != address(0), ERC7984InvalidReceiver(address(0)));
        return _update(operator, from, to, amount, memo);
    }

    /**
     * @dev Transfers the given amount of tokens from `from` to `to` and calls the `onConfidentialTransferReceived`
     * function on the recipient. `operator` is the account that initiated the transfer: it is forwarded to
     * {_update} and passed as `operator` to the recipient callback.
     *
     * If the recipient is a contract, it must implement {IERC7984Receiver-onConfidentialTransferReceived} and return
     * the acceptance magic value. Otherwise, the transfer reverts. See {ERC7984Utils-checkOnTransferReceived}.
     *
     * `msg.sender` receives a transient FHE allowance for the returned `transferred` amount.
     */
    function _transferAndCall(
        address operator,
        address from,
        address to,
        euint64 amount,
        bytes calldata data,
        bytes32 memo
    ) internal returns (euint64 transferred) {
        transferred = _transfer(operator, from, to, amount, memo);
        ERC7984Utils.checkOnTransferReceived(operator, from, to, transferred, data);
    }

    /**
     * @dev Safely moves up to `amount` from `from` to `to`, or mints/burns if `from`/`to` is the zero address.
     *
     * `operator` is the account that initiated the update: the holder itself, an approved operator, the signer of an
     * authorization, or the account that triggered a mint, burn, wrap or unwrap. It is not authenticated here and is
     * informational for extensions (e.g. screening or hooks). The base implementation ignores it.
     *
     * Emits a {ConfidentialTransfer} event with the successfully transferred amount and the given `memo`.
     */
    function _update(
        address operator,
        address from,
        address to,
        euint64 amount,
        bytes32 memo
    ) internal virtual returns (euint64 transferred) {
        ebool success;
        euint64 ptr;

        if (from == address(0)) {
            (success, ptr) = FHESafeMath.tryIncrease(_totalSupply, amount);
            FHE.allowThis(ptr);
            _totalSupply = ptr;
        } else {
            euint64 fromBalance = _balances[from];
            (success, ptr) = FHESafeMath.tryDecrease(fromBalance, amount);
            FHE.allowThis(ptr);
            FHE.allow(ptr, from);
            _balances[from] = ptr;
        }

        transferred = FHE.select(success, amount, FHE.asEuint64(0));

        if (to == address(0)) {
            ptr = FHE.sub(_totalSupply, transferred);
            FHE.allowThis(ptr);
            _totalSupply = ptr;
        } else {
            ptr = FHE.add(_balances[to], transferred);
            FHE.allowThis(ptr);
            FHE.allow(ptr, to);
            _balances[to] = ptr;
        }

        if (from != address(0)) FHE.allow(transferred, from);
        if (to != address(0)) FHE.allow(transferred, to);
        if (operator != from) FHE.allowTransient(transferred, operator);
        FHE.allowThis(transferred);
        emit ConfidentialTransfer(from, to, transferred, memo);
    }
}
