// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {KarryrStock} from "../shared/KarryrStock.sol";
import {ISplitTarget} from "../interfaces/ISplitTarget.sol";

/// @title KarryrPool — DEMO constant-product pool kAAPL/kUSD (no fee, single owner LP).
/// @notice Like most AMMs it caches its reserves in the token's ERC-20 (display) units, so a split must rescale the
///         cached share reserve in the same step the multiplier moves (applySplit, via KarryrControl); swaps are
///         paused between prepare and resume. exDividendAdjust lowers the cash reserve by amountPerShare x shares
///         at the ex-date (price falls by exactly the dividend per share); the removed cash is owed to the LP, who
///         also receives the pool's dividend as a holder.
contract KarryrPool is ISplitTarget {
    using SafeERC20 for IERC20;

    KarryrStock public immutable stock;
    IERC20 public immutable cash;
    address public immutable owner;
    address public control;
    bool public paused;

    uint256 public reserveShares; // display units (1e18 = one share)
    uint256 public reserveCash; // kUSD base units
    uint256 public lpExDividendOwed; // cash moved out of the price at ex-dividend, claimable by the LP

    event Liquidity(uint256 shares, uint256 cashAmount);
    event Swap(address indexed trader, bool sharesIn, uint256 amountIn, uint256 amountOut);
    event SplitPaused(uint64 indexed epoch, bool paused);
    event SplitApplied(uint64 indexed epoch, uint256 num, uint256 den, uint256 reserveShares, uint256 price);
    event ExDividend(uint256 indexed actionId, uint256 amountPerShare, uint256 cashRemoved, uint256 price);

    error NotOwner();
    error NotControl();
    error AlreadySet();
    error IsPaused();
    error Slippage();

    constructor(KarryrStock stock_, IERC20 cash_) {
        stock = stock_;
        cash = cash_;
        owner = msg.sender;
    }

    function setControl(address c) external {
        if (msg.sender != owner) revert NotOwner();
        if (control != address(0)) revert AlreadySet();
        control = c;
    }

    /// @return kUSD base units per 1e18 display share
    function price() public view returns (uint256) {
        return reserveShares == 0 ? 0 : reserveCash * 1e18 / reserveShares;
    }

    function addLiquidity(uint256 shares, uint256 cashAmount) external {
        if (msg.sender != owner) revert NotOwner();
        if (paused) revert IsPaused();
        stock.transferFrom(msg.sender, address(this), shares);
        cash.safeTransferFrom(msg.sender, address(this), cashAmount);
        reserveShares += shares;
        reserveCash += cashAmount;
        emit Liquidity(reserveShares, reserveCash);
    }

    function claimLpExDividend() external {
        if (msg.sender != owner) revert NotOwner();
        uint256 a = lpExDividendOwed;
        lpExDividendOwed = 0;
        cash.safeTransfer(owner, a);
    }

    function swapCashForShares(uint256 cashIn, uint256 minShares) external returns (uint256 out) {
        if (paused) revert IsPaused();
        out = reserveShares * cashIn / (reserveCash + cashIn);
        if (out < minShares) revert Slippage();
        cash.safeTransferFrom(msg.sender, address(this), cashIn);
        reserveCash += cashIn;
        reserveShares -= out;
        stock.transfer(msg.sender, out);
        emit Swap(msg.sender, false, cashIn, out);
    }

    function swapSharesForCash(uint256 sharesIn, uint256 minCash) external returns (uint256 out) {
        if (paused) revert IsPaused();
        out = reserveCash * sharesIn / (reserveShares + sharesIn);
        if (out < minCash) revert Slippage();
        stock.transferFrom(msg.sender, address(this), sharesIn);
        reserveShares += sharesIn;
        reserveCash -= out;
        cash.safeTransfer(msg.sender, out);
        emit Swap(msg.sender, true, sharesIn, out);
    }

    // ---- KarryrControl hooks

    uint256 public priceAtPause;

    /// @notice Post-split continuity: price now is within 1% of (price at pause) x den / num.
    function continuityOk(uint256 num, uint256 den) external view returns (bool) {
        if (priceAtPause == 0) return true;
        uint256 expected = priceAtPause * den / num;
        uint256 p = price();
        uint256 diff = p > expected ? p - expected : expected - p;
        return diff * 100 <= expected;
    }

    function setSplitPaused(uint64 epoch, bool p) external {
        if (msg.sender != control) revert NotControl();
        if (p) priceAtPause = price();
        paused = p;
        emit SplitPaused(epoch, p);
    }

    function applySplit(uint64 epoch, uint256 num, uint256 den) external {
        if (msg.sender != control) revert NotControl();
        reserveShares = reserveShares * num / den;
        emit SplitApplied(epoch, num, den, reserveShares, price());
    }

    function exDividendAdjust(uint256 actionId, uint256 amountPerShare) external {
        if (msg.sender != control) revert NotControl();
        uint256 drop = amountPerShare * reserveShares / 1e18;
        if (drop > reserveCash) drop = reserveCash;
        reserveCash -= drop;
        lpExDividendOwed += drop;
        emit ExDividend(actionId, amountPerShare, drop, price());
    }
}
