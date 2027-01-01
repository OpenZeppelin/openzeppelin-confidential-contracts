// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.3.0) (token/ERC7984/extensions/ERC7984Omnibus.sol)

pragma solidity ^0.8.26;

import {FHE, euint64, externalEuint64, externalEaddress, eaddress} from "@fhevm/solidity/lib/FHE.sol";
import {ERC7984} from "./../ERC7984.sol";

/**
 * @dev Extension of {ERC7984} that emits additional events for omnibus transfers.
 * These events contain encrypted addresses for the sub-account sender and recipient.
 *
 * NOTE: There is no onchain accounting for sub-accounts--integrators must track sub-account
 * balances externally.
 *
 * NOTE: Omnibus transfers do not call {IERC7984Receiver-onConfidentialTransferReceived} on `omnibusTo`.
 *
 * NOTE: To use existing handles for the sender, recipient and amount, pass them (see {HandleHelper-toExternal}) with an empty
 * `inputProof`. The caller *must* already be allowed by ACL for each handle.
 */
abstract contract ERC7984Omnibus is ERC7984 {
    /**
     * @dev Emitted when a confidential transfer is made representing the onchain settlement of
     * an omnibus transfer from `sender` to `recipient` of amount `amount`. Settlement occurs between
     * `omnibusFrom` and `omnibusTo` and is represented in a matching {IERC7984-ConfidentialTransfer} event.
     *
     * NOTE: `omnibusFrom` and `omnibusTo` get permanent ACL allowances for `sender` and `recipient`.
     */
    event OmnibusConfidentialTransfer(
        address indexed omnibusFrom,
        address indexed omnibusTo,
        eaddress sender,
        eaddress indexed recipient,
        euint64 amount
    );

    /// @dev Similar to {confidentialTransfer-address-externalEuint64-bytes}, but also grants sub-account address allowances and emits {OmnibusConfidentialTransfer}.
    function confidentialTransferOmnibus(
        address omnibusTo,
        externalEaddress externalSender,
        externalEaddress externalRecipient,
        externalEuint64 externalAmount,
        bytes calldata inputProof
    ) public virtual returns (euint64) {
        return
            confidentialTransferFromOmnibus(
                msg.sender,
                omnibusTo,
                externalSender,
                externalRecipient,
                externalAmount,
                inputProof
            );
    }

    /// @dev Similar to {confidentialTransferFrom-address-address-externalEuint64-bytes}, but also grants sub-account address allowances and emits {OmnibusConfidentialTransfer}.
    function confidentialTransferFromOmnibus(
        address omnibusFrom,
        address omnibusTo,
        externalEaddress externalSender,
        externalEaddress externalRecipient,
        externalEuint64 externalAmount,
        bytes calldata inputProof
    ) public virtual returns (euint64) {
        eaddress sender = FHE.fromExternal(externalSender, inputProof);
        eaddress recipient = FHE.fromExternal(externalRecipient, inputProof);
        euint64 amount = FHE.fromExternal(externalAmount, inputProof);

        return _confidentialTransferFromOmnibus(msg.sender, omnibusFrom, omnibusTo, sender, recipient, amount);
    }

    /**
     * @dev Handles the ACL allowances, does the transfer without a callback, and emits {OmnibusConfidentialTransfer}.
     * `operator` is the account that initiated the transfer (`msg.sender` for {confidentialTransferFromOmnibus}) and is
     * forwarded to {_transfer}.
     *
     * NOTE: Does not check ACL access to `sender`, `recipient`, or `amount` for `operator` or `msg.sender`.
     */
    function _confidentialTransferFromOmnibus(
        address operator,
        address omnibusFrom,
        address omnibusTo,
        eaddress sender,
        eaddress recipient,
        euint64 amount
    ) internal virtual returns (euint64) {
        FHE.allowThis(sender);
        FHE.allow(sender, omnibusFrom);
        FHE.allow(sender, omnibusTo);

        FHE.allowThis(recipient);
        FHE.allow(recipient, omnibusFrom);
        FHE.allow(recipient, omnibusTo);

        euint64 transferred = _transfer(operator, omnibusFrom, omnibusTo, amount, bytes32(0));
        emit OmnibusConfidentialTransfer(omnibusFrom, omnibusTo, sender, recipient, transferred);
        return transferred;
    }
}
