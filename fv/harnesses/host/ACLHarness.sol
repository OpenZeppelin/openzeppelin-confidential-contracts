// SPDX-License-Identifier: BSD-3-Clause-Clear
pragma solidity ^0.8.24;

import {ACL} from "../../../node_modules/@fhevm/host-contracts-cleartext/src/contracts/ACL.sol";

// Verification-only harness for fv/specs/FHEVMHost/acl.spec: the FHEVM host ACL with two views of its transient
// bookkeeping. `allowTransient` stores a permission at the transient slot keccak256(handle, account) and appends that
// key to a list whose length is in transient slot 0. No entry point of the ACL changes.
contract ACLHarness is ACL {
    function transientLength() external view returns (uint256 length) {
        assembly {
            length := tload(0)
        }
    }

    function transientKey(bytes32 handle, address account) external pure returns (uint256) {
        return uint256(keccak256(abi.encodePacked(handle, account)));
    }
}
