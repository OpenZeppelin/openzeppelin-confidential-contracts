// SPDX-License-Identifier: MIT
// OpenZeppelin Confidential Contracts (interfaces/IERC7572.sol)

pragma solidity >=0.4.16;

/**
 * @dev Interface of the ERC-7572 contract-level metadata standard, as defined in
 * https://eips.ethereum.org/EIPS/eip-7572[ERC-7572].
 */
interface IERC7572 {
    /// @dev Emitted when the contract URI is changed.
    event ContractURIUpdated();

    /// @dev Returns a URI pointing to the contract-level metadata.
    function contractURI() external view returns (string memory);
}
