// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {ZamaEthereumConfig} from "@fhevm/solidity/config/ZamaConfig.sol";
import {euint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC7984Receiver} from "../../../interfaces/IERC7984Receiver.sol";

contract ERC7984ReceiverMock is IERC7984Receiver, ZamaEthereumConfig {
    event ConfidentialTransferCallback(bool success);

    error InvalidInput(uint8 input);

    /**
     * Data should contain a plaintext `uint8` input:
     * - 0: return an invalid selector (transfer rejected)
     * - 1: return the valid selector (transfer accepted)
     * - 2: revert with a custom error
     * - 3: revert without reason
     */
    function onConfidentialTransferReceived(address, address, euint64, bytes calldata data) external returns (bytes4) {
        uint8 input = abi.decode(data, (uint8));

        if (input == 2) revert InvalidInput(input);
        if (input == 3) revert();

        bool success = input == 1;
        emit ConfidentialTransferCallback(success);

        return success ? IERC7984Receiver.onConfidentialTransferReceived.selector : bytes4(0);
    }
}
