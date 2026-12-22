// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {FHE, externalEuint64, euint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC7984} from "@openzeppelin/confidential-contracts/interfaces/IERC7984.sol";
import {HandleHelper} from "./../../utils/HandleHelper.sol";

contract SwapERC7984ToERC7984 {
    using HandleHelper for euint64;

    IERC7984 private _fromToken;
    IERC7984 private _toToken;

    constructor(IERC7984 fromToken, IERC7984 toToken) {
        _fromToken = fromToken;
        _toToken = toToken;
    }

    function swapConfidentialForConfidential(externalEuint64 amountInput, bytes calldata inputProof) public virtual {
        (bool isOperator, ) = _fromToken.isOperator(msg.sender, address(this));
        require(isOperator);

        euint64 amount = FHE.fromExternal(amountInput, inputProof);

        FHE.allowTransient(amount, address(_fromToken));
        euint64 amountTransferred = _fromToken.confidentialTransferFrom(
            msg.sender,
            address(this),
            amount.toExternal(),
            hex""
        );

        FHE.allowTransient(amountTransferred, address(_toToken));
        _toToken.confidentialTransfer(msg.sender, amountTransferred.toExternal(), hex"");
    }
}
