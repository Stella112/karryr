// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// Phase 0 probe: origin event on Base Sepolia.
contract ProbeOrigin {
    /// mode 0 = callback to Unichain dest, 1 = self-callback on Lasna
    event Ping(uint256 indexed id, uint256 indexed mode, uint256 indexed gasLimit);

    function ping(uint256 id, uint256 mode, uint256 gasLimit) external {
        emit Ping(id, mode, gasLimit);
    }
}
