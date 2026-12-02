// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title KarryrUsdRouter — DEMO pre-funded router, kUSD → Aave test USDC at a fixed 1:1 (both 6 decimals).
/// @notice Not a market. The owner pre-funds it with Aave test USDC from the Aave testnet faucet; it converts
///         the demo dividend currency (kUSD) so KarryrMandates can repay real Aave v3 debt. The kUSD it takes in
///         stays here. If the USDC float is insufficient, swap reverts and the mandate falls back to the wallet.
contract KarryrUsdRouter {
    using SafeERC20 for IERC20;

    IERC20 public immutable kusd;
    IERC20 public immutable usdc;

    event Swapped(address indexed caller, uint256 amount);

    error InsufficientFloat(uint256 needed, uint256 available);

    constructor(IERC20 kusd_, IERC20 usdc_) {
        kusd = kusd_;
        usdc = usdc_;
    }

    function float() external view returns (uint256) {
        return usdc.balanceOf(address(this));
    }

    function swap(uint256 amount) external returns (uint256) {
        uint256 f = usdc.balanceOf(address(this));
        if (f < amount) revert InsufficientFloat(amount, f);
        kusd.safeTransferFrom(msg.sender, address(this), amount);
        usdc.safeTransfer(msg.sender, amount);
        emit Swapped(msg.sender, amount);
        return amount;
    }
}
