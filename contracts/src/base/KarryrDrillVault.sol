// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title KarryrDrillVault — DELIBERATELY VULNERABLE. Testnet drill only.
/// @notice Stands in for "an issuer treasury contract with a bug". exploit() lets anyone take the whole balance, so the
///         live drill can show KarryrGuard catching a real unexplained outflow and freezing payouts on every chain.
///         Never use outside the drill.
contract KarryrDrillVault {
    IERC20 public immutable cash;

    constructor(IERC20 cash_) {
        cash = cash_;
    }

    /// @notice The bug: no access control.
    function exploit() external {
        cash.transfer(msg.sender, cash.balanceOf(address(this)));
    }
}
