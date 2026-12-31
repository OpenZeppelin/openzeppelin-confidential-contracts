// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.5.0) (token/ERC7984/utils/ERC7984HolderCapHookModule.sol)

pragma solidity ^0.8.27;

import {FHE, ebool, euint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC7984} from "./../../../interfaces/IERC7984.sol";
import {ERC7984HookModule} from "./ERC7984HookModule.sol";

/**
 * @dev An ERC-7984 hook module that limits the number of holders for a given token.
 *
 * The pre-transfer hook emits an encrypted compliance result via {ERC7984HookModule-_emitPreTransferResults}.
 *
 * NOTE: This module must be installed prior to minting any tokens. After the total supply is initialized,
 * it is not possible to guarantee that the number of holders is 0, so the module can not be installed.
 *
 * WARNING: This module may not function correctly with non-standard tokens such as fee on transfer.
 *
 * WARNING: This module notifies senders of the result of the pre-transfer hook, even for amounts they do not hold.
 * When the holder count is at the cap, a transfer that would add a holder without removing one is rejected, while
 * the same transfer to an existing holder is accepted. Any account, including one that holds no tokens, can
 * therefore learn for free whether the cap is reached and whether an arbitrary account holds tokens. Removing the
 * notification restricts this to holders, who learn it from the transferred amount at the cost of sending it when
 * the transfer is accepted.
 */
contract ERC7984HolderCapHookModule is ERC7984HookModule {
    /// @dev Emitted when the max holder count for a given token is set.
    event ERC7984HolderCapHookModuleMaxHolderCountSet(address indexed token, uint64 newMaxHolderCount);

    /// @dev The new max holder count `maxHolderCount` is invalid.
    error ERC7984HolderCapHookModuleInvalidMaxHolderCount(uint64 maxHolderCount);

    /**
     * The total supply of the token is already initialized.
     * This module must be installed before the total supply is initialized.
     */
    error ERC7984HolderCapHookModuleTotalSupplyInitialized();

    mapping(address => uint64) private _maxHolderCounts;
    mapping(address => euint64) private _holderCounts;

    /**
     * @dev Sets the max number of holders for the given token `token` to `maxHolderCount_`.
     *
     * `msg.sender` must be a module manager for `token`.
     **/
    function setMaxHolderCount(address token, uint64 maxHolderCount_) public virtual onlyModuleManager(token) {
        _setMaxHolderCount(token, maxHolderCount_);
    }

    /// @dev Gets max number of holders for the given token `token`.
    function maxHolderCount(address token) public view virtual returns (uint64) {
        return _maxHolderCounts[token];
    }

    /// @dev Gets current number of holders for the given token `token`.
    function holderCount(address token) public view virtual returns (euint64) {
        return _holderCounts[token];
    }

    /// @dev Sets the max holder count for a given token to `maxHolderCount_` and emits an event.
    function _setMaxHolderCount(address token, uint64 maxHolderCount_) internal virtual {
        require(maxHolderCount_ != 0, ERC7984HolderCapHookModuleInvalidMaxHolderCount(maxHolderCount_));
        _maxHolderCounts[token] = maxHolderCount_;
        emit ERC7984HolderCapHookModuleMaxHolderCountSet(token, maxHolderCount_);
    }

    /// @inheritdoc ERC7984HookModule
    function _preTransfer(
        address token,
        address operator,
        address from,
        address to,
        euint64 encryptedAmount
    ) internal override returns (ebool result) {
        result = super._preTransfer(token, operator, from, to, encryptedAmount);

        // in non trivial cases, check (and document) compliance.
        if (to != address(0) && to != from) {
            euint64 fromBalance = IERC7984(token).confidentialBalanceOf(from);
            euint64 toBalance = IERC7984(token).confidentialBalanceOf(to);

            _accessHandle(token, fromBalance);
            _accessHandle(token, toBalance);

            euint64 encryptedZero = FHE.asEuint64(0);

            // note, if from is address(0):
            // - fromBalance is an encrypted zero
            // - from will be (erroneously) removed from the holder count only encryptedAmount is a zero
            // that is fine because if encryptedAmount is a zero, then this value is dropped anyway.
            euint64 adjustedHolderCount = FHE.add(
                FHE.sub(holderCount(token), FHE.asEuint64(FHE.eq(fromBalance, encryptedAmount))),
                FHE.asEuint64(FHE.and(FHE.eq(toBalance, encryptedZero), FHE.ne(encryptedAmount, encryptedZero)))
            );
            ebool compliant = FHE.le(adjustedHolderCount, maxHolderCount(token));
            _emitPreTransferResults(token, from, to, encryptedAmount, compliant, bytes32(0));

            // integrate this module compliance result into the super result.
            result = FHE.and(result, compliant);
        }
    }

    /// @inheritdoc ERC7984HookModule
    function _postTransfer(
        address token,
        address operator,
        address from,
        address to,
        euint64 encryptedAmount
    ) internal virtual override {
        super._postTransfer(token, operator, from, to, encryptedAmount);

        if (from == to) return;

        euint64 fromBalance = IERC7984(token).confidentialBalanceOf(from);
        euint64 toBalance = IERC7984(token).confidentialBalanceOf(to);

        _accessHandle(token, fromBalance);
        _accessHandle(token, toBalance);

        euint64 encryptedZero = FHE.asEuint64(0);
        ebool transferNotZero = FHE.ne(encryptedAmount, encryptedZero);
        euint64 newHolderCount = holderCount(token);

        if (to != address(0)) {
            ebool addHolder = FHE.and(transferNotZero, FHE.eq(toBalance, encryptedAmount));
            newHolderCount = FHE.add(newHolderCount, FHE.asEuint64(addHolder));
        }

        if (from != address(0)) {
            ebool subHolder = FHE.and(transferNotZero, FHE.eq(fromBalance, encryptedZero));
            newHolderCount = FHE.sub(newHolderCount, FHE.asEuint64(subHolder));
        }

        _holderCounts[token] = newHolderCount;
        FHE.allowThis(newHolderCount);
    }

    /**
     * @dev See {ERC7984HookModule-_onInstall}. The `initData` must contain the initial max holder count for the token
     * as a standard ABI encoded uint64.
     **/
    function _onInstall(address token, bytes calldata initData) internal virtual override {
        require(
            !FHE.isInitialized(IERC7984(token).confidentialTotalSupply()),
            ERC7984HolderCapHookModuleTotalSupplyInitialized()
        );
        _holderCounts[token] = euint64.wrap(0);

        super._onInstall(token, initData);

        uint64 maxHolderCount_ = abi.decode(initData, (uint64));
        _setMaxHolderCount(token, maxHolderCount_);
    }
}
