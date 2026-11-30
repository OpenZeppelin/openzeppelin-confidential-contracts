// SPDX-License-Identifier: BSD-3-Clause-Clear
pragma solidity ^0.8.24;

import {FHEVMExecutor} from "../../../node_modules/@fhevm/host-contracts-cleartext/src/contracts/FHEVMExecutor.sol";

// Verification-only harness for fv/specs/FHEVMHost/executor.spec: the FHEVM host executor with two pure helpers that
// CVL cannot compute, the type byte of a handle and a handle read as a number. No entry point of the executor changes.
contract FHEVMExecutorHarness is FHEVMExecutor {
    function typeOfHandle(bytes32 handle) external pure returns (uint8) {
        return uint8(_typeOf(handle));
    }

    function asUint(bytes32 x) external pure returns (uint256) {
        return uint256(x);
    }
}
