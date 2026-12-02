// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.5.2) (interfaces/IERC7984Receiver.sol)
pragma solidity >=0.8.24;

import {euint64} from "@fhevm/solidity/lib/FHE.sol";

/// @dev Interface for contracts that can receive ERC7984 transfers with a callback.
interface IERC7984Receiver {
    /**
     * @dev Called upon receiving a confidential token transfer.
     *
     * It must return its Solidity selector to confirm the token transfer. If any other value is returned or the
     * interface is not implemented by the recipient, the transfer will be reverted.
     *
     * The selector can be obtained in Solidity with `IERC7984Receiver.onConfidentialTransferReceived.selector`.
     */
    function onConfidentialTransferReceived(
        address operator,
        address from,
        euint64 amount,
        bytes calldata data
    ) external returns (bytes4);
}
