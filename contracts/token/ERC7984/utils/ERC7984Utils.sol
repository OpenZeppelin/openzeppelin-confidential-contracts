// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.5.2) (token/ERC7984/utils/ERC7984Utils.sol)
pragma solidity ^0.8.26;

import {euint64} from "@fhevm/solidity/lib/FHE.sol";

import {IERC7984Receiver} from "../../../interfaces/IERC7984Receiver.sol";
import {ERC7984} from "../ERC7984.sol";

/// @dev Library that provides common {ERC7984} utility functions.
library ERC7984Utils {
    /**
     * @dev Performs an acceptance check for the provided `operator` by calling
     * {IERC7984Receiver-onConfidentialTransferReceived} on the `to` address. The `operator` is generally the address
     * that initiated the token transfer (i.e. `msg.sender`).
     *
     * The acceptance call is not executed and treated as a no-op if the target address doesn't contain code (i.e. an
     * EOA). Otherwise, the recipient must implement {IERC7984Receiver-onConfidentialTransferReceived} and return the
     * acceptance magic value to accept the transfer.
     */
    function checkOnTransferReceived(
        address operator,
        address from,
        address to,
        euint64 amount,
        bytes calldata data
    ) internal {
        if (to.code.length > 0) {
            try IERC7984Receiver(to).onConfidentialTransferReceived(operator, from, amount, data) returns (
                bytes4 retval
            ) {
                if (retval != IERC7984Receiver.onConfidentialTransferReceived.selector) {
                    // Token rejected
                    revert ERC7984.ERC7984InvalidReceiver(to);
                }
            } catch (bytes memory reason) {
                if (reason.length == 0) {
                    // non-IERC7984Receiver implementer
                    revert ERC7984.ERC7984InvalidReceiver(to);
                } else {
                    assembly ("memory-safe") {
                        revert(add(reason, 0x20), mload(reason))
                    }
                }
            }
        }
    }
}
