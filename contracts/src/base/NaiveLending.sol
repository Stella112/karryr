// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

interface IPoolPrice {
    function price() external view returns (uint256);
}

/// @title NaiveLending — CONTROL MARKET for the split demo. Not part of KARRYR.
/// @notice A typical lending market that knows nothing about splits: it records collateral as the ERC-20 amount
///         received at deposit and prices it with the live market (the demo pool). After a 10-for-1 split the
///         market price falls 10x but the recorded collateral does not grow, so a healthy borrower becomes
///         liquidatable. KarryrLending (raw units + a rescaled reference price) does not have this problem.
contract NaiveLending {
    using SafeERC20 for IERC20;

    IERC20 public immutable shares;
    IERC20 public immutable cash;
    IPoolPrice public immutable oracle;
    uint256 public constant LTV_BPS = 5000;
    uint256 public constant LIQ_BPS = 8000;

    mapping(address => uint256) public collateral; // ERC-20 (display) units recorded at deposit
    mapping(address => uint256) public debt;

    event Deposited(address indexed user, uint256 amount);
    event Borrowed(address indexed user, uint256 amount);
    event Liquidated(address indexed user, address indexed liquidator, uint256 collateral, uint256 debtRepaid);

    error Unhealthy();
    error Healthy();

    constructor(IERC20 shares_, IERC20 cash_, IPoolPrice oracle_) {
        shares = shares_;
        cash = cash_;
        oracle = oracle_;
    }

    function collateralValue(address u) public view returns (uint256) {
        return collateral[u] * oracle.price() / 1e18;
    }

    function isLiquidatable(address u) public view returns (bool) {
        return debt[u] > 0 && debt[u] * 10_000 > collateralValue(u) * LIQ_BPS;
    }

    function deposit(uint256 amount) external {
        shares.safeTransferFrom(msg.sender, address(this), amount);
        collateral[msg.sender] += amount;
        emit Deposited(msg.sender, amount);
    }

    function borrow(uint256 amount) external {
        debt[msg.sender] += amount;
        if (debt[msg.sender] * 10_000 > collateralValue(msg.sender) * LTV_BPS) revert Unhealthy();
        cash.safeTransfer(msg.sender, amount);
        emit Borrowed(msg.sender, amount);
    }

    function liquidate(address u) external {
        if (!isLiquidatable(u)) revert Healthy();
        uint256 d = debt[u];
        uint256 c = collateral[u];
        cash.safeTransferFrom(msg.sender, address(this), d);
        debt[u] = 0;
        collateral[u] = 0;
        shares.safeTransfer(msg.sender, c);
        emit Liquidated(u, msg.sender, c, d);
    }
}
