// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {FHE, euint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC20} from "@openzeppelin/contracts/interfaces/IERC20.sol";
import {ERC7984ERC20Wrapper, ERC7984} from "../../../../token/ERC7984/extensions/ERC7984ERC20Wrapper.sol";
import {ERC7984Mock} from "../ERC7984Mock.sol";

contract ERC7984ERC20WrapperMock is ERC7984ERC20Wrapper, ERC7984Mock {
    bool public refuseFinalizeUnwrap;
    bool public silentlyFailUpdate;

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
    ) internal virtual override(ERC7984ERC20Wrapper, ERC7984Mock) returns (euint64) {
        return super._update(operator, from, to, silentlyFailUpdate ? FHE.asEuint64(0) : amount, memo);
    }
}
