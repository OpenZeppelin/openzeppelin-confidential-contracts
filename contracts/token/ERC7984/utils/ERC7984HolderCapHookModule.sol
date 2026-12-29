// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.5.0) (token/ERC7984/utils/ERC7984HolderCapHookModule.sol)

pragma solidity ^0.8.27;

import {FHE, ebool, euint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC7984} from "./../../../interfaces/IERC7984.sol";
import {ERC7984HookModule} from "./ERC7984HookModule.sol";

/**
 * @dev An ERC-7984 hook module that limits the number of holders for a given token.
 *
 * NOTE: This module must be installed prior to minting any tokens. After the total supply is initialized,
 * it is not possible to guarantee that the number of holders is 0, so the module can not be installed.
 *
 * WARNING: This module may not function correctly with non-standard tokens such as fee on transfer.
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
     *
     * NOTE: The max holder count may be set below the current holder count. No holder is removed in that case: a
     * transfer that adds a holder is only allowed if the holder count after the transfer does not exceed the max, and
     * transfers to existing holders remain allowed.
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

        // in non trivial cases, check compliance.
        if (to != address(0) && to != from) {
            euint64 fromBalance = IERC7984(token).confidentialBalanceOf(from);
            euint64 toBalance = IERC7984(token).confidentialBalanceOf(to);

            _accessHandle(token, fromBalance);
            _accessHandle(token, toBalance);

            // Transfers to an existing holder are always compliant, even if the holder count is above the cap (e.g.
            // after the cap is lowered). Otherwise, `to` becomes a holder and `from` stops being one if it sends its
            // full balance, so the transfer is compliant iff `holderCount - fromExits + 1 <= maxHolderCount`, written
            // below as `holderCount - fromExits < maxHolderCount`.
            //
            // A zero amount needs no special case: zero is transferred whether or not it is marked compliant. This
            // covers mints (`fromBalance` is zero) and the only case where the subtraction can underflow.
            ebool fromExits = FHE.eq(fromBalance, encryptedAmount);
            ebool compliant = FHE.or(
                FHE.ne(toBalance, 0),
                FHE.lt(FHE.sub(holderCount(token), FHE.asEuint64(fromExits)), maxHolderCount(token))
            );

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
