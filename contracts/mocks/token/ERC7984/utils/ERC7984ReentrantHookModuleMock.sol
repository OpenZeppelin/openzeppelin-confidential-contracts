// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {ZamaEthereumConfig} from "@fhevm/solidity/config/ZamaConfig.sol";
import {FHE, ebool, euint64, externalEuint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC7984} from "../../../../interfaces/IERC7984.sol";
import {ERC7984HookModule} from "../../../../token/ERC7984/utils/ERC7984HookModule.sol";

/**
 * @dev Hook module that is also an operator, and spends from `holder` again, as the same operator, from within the
 * pre or post transfer hook of its own spend. The pre transfer hook runs before the outer spend reads the operator
 * limit, and the post transfer hook after it settles it. It reenters once per {spend}, and not from the hooks of other
 * transfers (e.g. mints).
 */
contract ERC7984ReentrantHookModuleMock is ERC7984HookModule, ZamaEthereumConfig {
    externalEuint64 private _reentrantAmount;
    bytes private _inputProof;
    bool private _reenterOnPostTransfer;
    bool private _armed;

    function spend(
        IERC7984 token,
        address holder,
        externalEuint64 amount,
        externalEuint64 reentrantAmount,
        bytes calldata inputProof,
        bool reenterOnPostTransfer
    ) external {
        _reentrantAmount = reentrantAmount;
        _inputProof = inputProof;
        _reenterOnPostTransfer = reenterOnPostTransfer;
        _armed = true;
        token.confidentialTransferFrom(holder, address(this), amount, inputProof);
        require(!_armed, "hook did not reenter");
    }

    function _preTransfer(address token, address, address from, address, euint64) internal override returns (ebool) {
        if (!_reenterOnPostTransfer) _reenter(token, from);
        return FHE.asEbool(true);
    }

    function _postTransfer(address token, address, address from, address, euint64) internal override {
        if (_reenterOnPostTransfer) _reenter(token, from);
    }

    function _reenter(address token, address from) private {
        if (!_armed) return;
        _armed = false;
        IERC7984(token).confidentialTransferFrom(from, address(this), _reentrantAmount, _inputProof);
    }
}
