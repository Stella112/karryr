// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {KarryrStock} from "./KarryrStock.sol";
import {ICustody} from "../interfaces/ICustody.sol";

/// @title KarryrLending — minimal lending market: kAAPL collateral, kUSD debt.
/// @notice Collateral value = display balance x reference price. The contract holds depositors' kAAPL, so on-chain
///         it is a holder; KARRYR Rights attributes the dividend to the depositor via Deposited/Withdrawn and
///         `custodyRawAt` (timestamped checkpoints, re-verified by KarryrPayout).
///         Split hooks (KARRYR Sync, via KarryrControl): pause -> applySplit (price x den / num, so collateral value
///         is unchanged when the multiplier moves by num / den) -> resume. Repay is never paused.
contract KarryrLending is ICustody {
    using SafeERC20 for IERC20;

    KarryrStock public immutable stock;
    IERC20 public immutable cash;
    address public immutable owner;
    address public control; // set once; split hooks
    bool public paused;

    uint256 public price; // kUSD base units (6 dp) per 1e18 display share
    uint256 public constant LTV_BPS = 5000; // max borrow
    uint256 public constant LIQ_BPS = 8000; // liquidation threshold

    mapping(address => uint256) public collateralRaw;
    mapping(address => uint256) public debt;

    struct Ckpt {
        uint64 time;
        uint192 raw;
    }

    mapping(address => Ckpt[]) internal _ck;

    event Deposited(address indexed user, uint256 amountRaw, uint256 time);
    event Withdrawn(address indexed user, uint256 amountRaw, uint256 time);
    event Borrowed(address indexed user, uint256 amount);
    event Repaid(address indexed user, uint256 amount);
    event Liquidated(address indexed user, address indexed liquidator, uint256 collateralRaw, uint256 debtRepaid);
    event PriceSet(uint256 price);
    event SplitPaused(uint64 indexed epoch, bool paused);
    event SplitApplied(uint64 indexed epoch, uint256 num, uint256 den, uint256 newPrice);

    error NotOwner();
    error Unhealthy();
    error Healthy();
    error ZeroAmount();
    error NotControl();
    error AlreadySet();
    error IsPaused();

    constructor(KarryrStock stock_, IERC20 cash_, uint256 price_) {
        stock = stock_;
        cash = cash_;
        owner = msg.sender;
        price = price_;
    }

    function setPrice(uint256 p) external {
        if (msg.sender != owner) revert NotOwner();
        price = p;
        emit PriceSet(p);
    }

    function setControl(address c) external {
        if (msg.sender != owner) revert NotOwner();
        if (control != address(0)) revert AlreadySet();
        control = c;
    }

    modifier whenNotPaused() {
        if (paused) revert IsPaused();
        _;
    }

    // ---- split hooks (KarryrControl only)

    function setSplitPaused(uint64 epoch, bool p) external {
        if (msg.sender != control) revert NotControl();
        paused = p;
        emit SplitPaused(epoch, p);
    }

    function applySplit(uint64 epoch, uint256 num, uint256 den) external {
        if (msg.sender != control) revert NotControl();
        price = price * den / num;
        emit SplitApplied(epoch, num, den, price);
    }

    // ---- views

    function collateralValue(address u) public view returns (uint256) {
        return stock.toDisplay(collateralRaw[u]) * price / 1e18;
    }

    function maxBorrow(address u) public view returns (uint256) {
        return collateralValue(u) * LTV_BPS / 10_000;
    }

    function isLiquidatable(address u) public view returns (bool) {
        return debt[u] > 0 && debt[u] * 10_000 > collateralValue(u) * LIQ_BPS;
    }

    function custodyRawAt(address beneficiary, uint256 t) external view returns (uint256) {
        Ckpt[] storage ck = _ck[beneficiary];
        uint256 lo;
        uint256 hi = ck.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) / 2;
            if (ck[mid].time <= t) lo = mid + 1;
            else hi = mid;
        }
        return lo == 0 ? 0 : ck[lo - 1].raw;
    }

    // ---- actions

    function deposit(uint256 amountRaw) external whenNotPaused {
        if (amountRaw == 0) revert ZeroAmount();
        stock.transferRawFrom(msg.sender, address(this), amountRaw);
        _setCollateral(msg.sender, collateralRaw[msg.sender] + amountRaw);
        emit Deposited(msg.sender, amountRaw, block.timestamp);
    }

    function withdraw(uint256 amountRaw) external whenNotPaused {
        if (amountRaw == 0) revert ZeroAmount();
        _setCollateral(msg.sender, collateralRaw[msg.sender] - amountRaw);
        if (debt[msg.sender] > maxBorrow(msg.sender)) revert Unhealthy();
        stock.transferRaw(msg.sender, amountRaw);
        emit Withdrawn(msg.sender, amountRaw, block.timestamp);
    }

    function borrow(uint256 amount) external whenNotPaused {
        debt[msg.sender] += amount;
        if (debt[msg.sender] > maxBorrow(msg.sender)) revert Unhealthy();
        cash.safeTransfer(msg.sender, amount);
        emit Borrowed(msg.sender, amount);
    }

    /// @notice Always open (also during a split).
    function repay(address onBehalfOf, uint256 amount) external {
        if (amount > debt[onBehalfOf]) amount = debt[onBehalfOf];
        cash.safeTransferFrom(msg.sender, address(this), amount);
        debt[onBehalfOf] -= amount;
        emit Repaid(onBehalfOf, amount);
    }

    /// @notice Liquidator repays the whole debt and takes all collateral.
    function liquidate(address u) external whenNotPaused {
        if (!isLiquidatable(u)) revert Healthy();
        uint256 d = debt[u];
        uint256 c = collateralRaw[u];
        cash.safeTransferFrom(msg.sender, address(this), d);
        debt[u] = 0;
        _setCollateral(u, 0);
        stock.transferRaw(msg.sender, c);
        emit Withdrawn(u, c, block.timestamp);
        emit Liquidated(u, msg.sender, c, d);
    }

    function _setCollateral(address u, uint256 v) internal {
        collateralRaw[u] = v;
        Ckpt[] storage ck = _ck[u];
        uint256 n = ck.length;
        if (n > 0 && ck[n - 1].time == block.timestamp) ck[n - 1].raw = uint192(v);
        else ck.push(Ckpt(uint64(block.timestamp), uint192(v)));
    }
}
