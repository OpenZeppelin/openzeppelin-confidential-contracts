// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (last updated v0.6.0-rc.0) (interfaces/IERC7984.sol)
pragma solidity >=0.8.24;

import {euint64, externalEuint64} from "@fhevm/solidity/lib/FHE.sol";
import {IERC165} from "@openzeppelin/contracts/interfaces/IERC165.sol";

/// @dev Draft interface for a confidential fungible token standard utilizing the Zama FHE library.
interface IERC7984 is IERC165 {
    /**
     * @dev Emitted when the expiration timestamp or spending allowance for an operator `operator` are updated for a
     * given `holder`. The operator may move up to `limit` tokens on behalf of the holder until the timestamp `until`.
     * A `limit` of `~bytes32(0)` means the operator is unlimited and may move any amount of tokens.
     */
    event OperatorSet(address indexed holder, address indexed operator, uint48 until, euint64 limit);

    /// @dev Emitted when a confidential transfer is made from `from` to `to` of encrypted amount `amount`.
    event ConfidentialTransfer(address indexed from, address indexed to, euint64 amount, bytes32 indexed memo);

    /**
     * @dev Emitted when an encrypted amount is disclosed.
     *
     * Accounts with access to the encrypted amount `encryptedAmount` that is also accessible to this contract
     * should be able to disclose the amount. This functionality is implementation specific.
     */
    event AmountDisclosed(euint64 indexed encryptedAmount, uint256 amount);

    /// @dev Returns the name of the token.
    function name() external view returns (string memory);

    /// @dev Returns the symbol of the token.
    function symbol() external view returns (string memory);

    /// @dev Returns the number of decimals of the token. Recommended to be 6.
    function decimals() external view returns (uint8);

    /// @dev Returns the confidential total supply of the token.
    function confidentialTotalSupply() external view returns (euint64);

    /// @dev Returns the confidential balance of the account `account`.
    function confidentialBalanceOf(address account) external view returns (euint64);

    /**
     * @dev Returns whether `spender` is currently an operator for `holder`, along with its remaining encrypted
     * spending allowance. An allowance of `~bytes32(0)` means the operator is not constrained by a limit.
     */
    function isOperator(address holder, address spender) external view returns (bool, euint64);

    /**
     * @dev Sets `operator` as an operator for `holder` until the timestamp `until`, with `limit` as its encrypted
     * spending allowance. The allowance is consumed by the transfers the operator initiates, and a transfer that
     * exceeds the remaining allowance moves nothing.
     *
     * NOTE: Passing `~bytes32(0)` as the `limit` handle sets an unlimited operator, which may transfer any amount of
     * tokens on behalf of the holder while approved.
     *
     * IMPORTANT: As with ERC-20 `approve`, changing the limit of an operator brings the risk that the operator may use
     * both the old and the new limit by unfortunate transaction ordering. One possible solution to mitigate this race
     * condition is to first revoke the operator, or set its limit to 0, and set the desired limit afterwards.
     */
    function setOperator(address operator, uint48 until, externalEuint64 limit, bytes calldata inputProof) external;

    /**
     * @dev Transfers the encrypted amount `encryptedAmount` to `to` with the given input proof `inputProof`.
     *
     * Returns the encrypted amount that was actually transferred.
     *
     * NOTE: To transfer an existing encrypted amount, pass its handle as `encryptedAmount` (see
     * {HandleHelper-toExternal}) with an empty `inputProof`.
     */
    function confidentialTransfer(
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof
    ) external returns (euint64);

    /**
     * @dev Similar to {confidentialTransfer-address-externalEuint64-bytes} but with a `memo` that is emitted in the
     * {ConfidentialTransfer} event.
     */
    function confidentialTransfer(
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes32 memo
    ) external returns (euint64 transferred);

    /**
     * @dev Transfers the encrypted amount `encryptedAmount` from `from` to `to` with the given input proof
     * `inputProof`. `msg.sender` must be either `from` or an operator for `from`.
     *
     * Returns the encrypted amount that was actually transferred.
     */
    function confidentialTransferFrom(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof
    ) external returns (euint64);

    /**
     * @dev Similar to {confidentialTransferFrom-address-address-externalEuint64-bytes} but with a `memo` that is
     * emitted in the {ConfidentialTransfer} event.
     */
    function confidentialTransferFrom(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes32 memo
    ) external returns (euint64 transferred);

    /**
     * @dev Similar to {confidentialTransfer-address-externalEuint64-bytes} but with a callback to `to` after
     * the transfer.
     *
     * The callback is made to the {IERC7984Receiver-onConfidentialTransferReceived} function on the
     * to address with the actual transferred amount (may differ from the given `encryptedAmount`) and the given
     * data `data`.
     */
    function confidentialTransferAndCall(
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes calldata data
    ) external returns (euint64 transferred);

    /**
     * @dev Similar to {confidentialTransferAndCall-address-externalEuint64-bytes-bytes} but with a `memo` that is
     * emitted in the {ConfidentialTransfer} event.
     */
    function confidentialTransferAndCall(
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes calldata data,
        bytes32 memo
    ) external returns (euint64 transferred);

    /**
     * @dev Similar to {confidentialTransferFrom-address-address-externalEuint64-bytes} but with a callback to `to`
     * after the transfer.
     */
    function confidentialTransferFromAndCall(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes calldata data
    ) external returns (euint64 transferred);

    /**
     * @dev Similar to {confidentialTransferFromAndCall-address-address-externalEuint64-bytes-bytes} but with a `memo`
     * that is emitted in the {ConfidentialTransfer} event.
     */
    function confidentialTransferFromAndCall(
        address from,
        address to,
        externalEuint64 encryptedAmount,
        bytes calldata inputProof,
        bytes calldata data,
        bytes32 memo
    ) external returns (euint64 transferred);
}
