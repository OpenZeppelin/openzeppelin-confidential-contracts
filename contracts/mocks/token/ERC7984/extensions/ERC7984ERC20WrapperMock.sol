// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {FHE, euint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC20} from "@openzeppelin/contracts/interfaces/IERC20.sol";
import {Address} from "@openzeppelin/contracts/utils/Address.sol";
import {IERC7984Receiver} from "../../../../interfaces/IERC7984Receiver.sol";
import {ERC7984ERC20Wrapper, ERC7984} from "../../../../token/ERC7984/extensions/ERC7984ERC20Wrapper.sol";
import {ERC7984Mock} from "../ERC7984Mock.sol";

contract ERC7984ERC20WrapperMock is ERC7984ERC20Wrapper, ERC7984Mock {
    bool public refuseFinalizeUnwrap;
    bool public silentlyFailUpdate;
    address public reenterOnTransferFrom;
    address public callOnTransferFrom;
    bytes public callOnTransferData;

    error FinalizeUnwrapRefused();

    constructor(
        IERC20 token,
        string memory name,
        string memory symbol
    ) ERC7984ERC20Wrapper(token) ERC7984Mock(name, symbol) {}

    function setRefuseFinalizeUnwrap(bool refuse) public {
        refuseFinalizeUnwrap = refuse;
    }

    /// @dev Make {_update} silently move nothing instead of reverting, as a rejecting transfer hook would.
    function setSilentlyFailUpdate(bool fail) public {
        silentlyFailUpdate = fail;
    }

    /// @dev Call the receiver callback of `account` whenever it sends tokens, as a transfer hook depositing into it would.
    function setReenterOnTransferFrom(address account) public {
        reenterOnTransferFrom = account;
    }

    /// @dev Call `account` with `data` whenever it sends tokens, as a transfer hook calling back into it would.
    function setCallOnTransferFrom(address account, bytes calldata data) public {
        callOnTransferFrom = account;
        callOnTransferData = data;
    }

    function finalizeUnwrap(
        bytes32 unwrapRequestId,
        uint64 unwrapAmountCleartext,
        bytes calldata decryptionProof
    ) public virtual override {
        require(!refuseFinalizeUnwrap, FinalizeUnwrapRefused());
        super.finalizeUnwrap(unwrapRequestId, unwrapAmountCleartext, decryptionProof);
    }

    function supportsInterface(bytes4 interfaceId) public view override(ERC7984ERC20Wrapper, ERC7984) returns (bool) {
        return super.supportsInterface(interfaceId);
    }

    function decimals() public view override(ERC7984ERC20Wrapper, ERC7984) returns (uint8) {
        return super.decimals();
    }

    function _update(
        address operator,
        address from,
        address to,
        euint64 amount,
        bytes32 memo
    ) internal virtual override(ERC7984ERC20Wrapper, ERC7984Mock) returns (euint64 transferred) {
        transferred = super._update(operator, from, to, silentlyFailUpdate ? FHE.asEuint64(0) : amount, memo);
        if (from != address(0) && to != address(0) && from == reenterOnTransferFrom) {
            IERC7984Receiver(from).onConfidentialTransferReceived(operator, to, transferred, "");
        }
        if (from != address(0) && to != address(0) && from == callOnTransferFrom) {
            Address.functionCall(from, callOnTransferData);
        }
    }
}
