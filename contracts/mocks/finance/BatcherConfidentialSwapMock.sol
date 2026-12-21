// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {ZamaEthereumConfig} from "@fhevm/solidity/config/ZamaConfig.sol";
import {FHE, ebool, euint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC20} from "@openzeppelin/contracts/interfaces/IERC20.sol";
import {BatcherConfidential} from "./../../finance/BatcherConfidential.sol";
import {HandleHelper} from "./../../utils/HandleHelper.sol";
import {ExchangeMock} from "./../finance/ExchangeMock.sol";

abstract contract BatcherConfidentialSwapMock is ZamaEthereumConfig, BatcherConfidential {
    using HandleHelper for euint64;

    ExchangeMock public exchange;
    address public admin;
    ExecuteOutcome public outcome = ExecuteOutcome.Complete;
    bool public partialTransfersToToken;
    uint64 public minExchangeRate;

    constructor(ExchangeMock exchange_, address admin_) {
        exchange = exchange_;
        admin = admin_;
    }

    function routeDescription() public pure override returns (string memory) {
        return "Exchange fromToken for toToken by swapping through the mock exchange.";
    }

    function setExecutionOutcome(ExecuteOutcome outcome_) public {
        outcome = outcome_;
    }

    function setPartialTransfersToToken(bool value) public {
        partialTransfersToToken = value;
    }

    function setMinExchangeRate(uint64 minExchangeRate_) public {
        minExchangeRate = minExchangeRate_;
    }

    /// @dev Join the current batch on behalf of `to` without transferring any tokens in.
    function joinUnbacked(address to, uint64 amount) public {
        _join(to, FHE.asEuint64(amount));
    }

    /// @dev Join the current batch with `amount` of the caller's {fromToken}, through the {onConfidentialTransferReceived}
    /// hook. Requires this contract to be an operator of the caller on {fromToken}.
    function join(uint64 amount) public {
        euint64 ciphertext = FHE.asEuint64(amount);
        FHE.allowTransient(ciphertext, address(fromToken()));
        fromToken().confidentialTransferFromAndCall(msg.sender, address(this), ciphertext.toExternal(), hex"", hex"");
    }

    function quit(uint256 batchId, address recipient) public virtual override returns (euint64) {
        euint64 amount = super.quit(batchId, recipient);
        FHE.allow(totalDeposits(batchId), admin);
        return amount;
    }

    function _join(address to, euint64 amount) internal virtual override returns (ebool success, euint64 joinedAmount) {
        (success, joinedAmount) = super._join(to, amount);
        FHE.allow(totalDeposits(currentBatchId()), admin);
    }

    function _validateExchangeRate(uint64 exchangeRate_) internal view virtual override returns (bool) {
        return super._validateExchangeRate(exchangeRate_) && exchangeRate_ >= minExchangeRate;
    }

    function _executeRoute(uint256, uint256 unwrapAmount) internal override returns (ExecuteOutcome) {
        if (outcome == ExecuteOutcome.Complete || (outcome == ExecuteOutcome.Partial && partialTransfersToToken)) {
            // Approve exchange to spend unwrapped tokens
            uint256 rawAmount = unwrapAmount * fromToken().rate();
            IERC20(fromToken().underlying()).approve(address(exchange), rawAmount);

            // Swap unwrapped tokens via exchange
            exchange.swapAToB(rawAmount);
        }
        return outcome;
    }
}
