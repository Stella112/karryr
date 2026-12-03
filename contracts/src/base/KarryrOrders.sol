// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {KarryrStock} from "../shared/KarryrStock.sol";
import {ISplitTarget} from "../interfaces/ISplitTarget.sol";

/// @title KarryrOrders — DEMO limit sell orders on kAAPL (shares escrowed, buyer pays kUSD).
/// @notice Orders are in display units and a per-share limit price. On a split (via KarryrControl) every open
///         order is rescaled: amount x num / den, limit price x den / num — the order's total value is unchanged.
///         Fills and new orders are paused between prepare and resume; cancel stays open.
contract KarryrOrders is ISplitTarget {
    using SafeERC20 for IERC20;

    uint256 public constant MAX_OPEN = 50; // bounds the rescale loop

    struct Order {
        address seller;
        uint256 amount; // display units
        uint256 limitPrice; // kUSD base units per 1e18 display share
        bool open;
    }

    KarryrStock public immutable stock;
    IERC20 public immutable cash;
    address public immutable owner;
    address public control;
    bool public paused;
    Order[] public orders;
    uint256[] internal _open;

    event Placed(uint256 indexed id, address indexed seller, uint256 amount, uint256 limitPrice);
    event Filled(uint256 indexed id, address indexed buyer, uint256 amount, uint256 cost);
    event Cancelled(uint256 indexed id);
    event Rescaled(uint256 indexed id, uint256 amount, uint256 limitPrice);
    event SplitPaused(uint64 indexed epoch, bool paused);

    error NotOwner();
    error NotControl();
    error AlreadySet();
    error IsPaused();
    error NotOpen();
    error NotSeller();
    error TooMany();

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

    function openCount() external view returns (uint256) {
        return _open.length;
    }

    function place(uint256 amount, uint256 limitPrice) external returns (uint256 id) {
        if (paused) revert IsPaused();
        if (_open.length >= MAX_OPEN) revert TooMany();
        stock.transferFrom(msg.sender, address(this), amount);
        id = orders.length;
        orders.push(Order(msg.sender, amount, limitPrice, true));
        _open.push(id);
        emit Placed(id, msg.sender, amount, limitPrice);
    }

    function fill(uint256 id) external {
        if (paused) revert IsPaused();
        Order storage o = orders[id];
        if (!o.open) revert NotOpen();
        _close(id);
        uint256 cost = o.amount * o.limitPrice / 1e18;
        cash.safeTransferFrom(msg.sender, o.seller, cost);
        stock.transfer(msg.sender, o.amount);
        emit Filled(id, msg.sender, o.amount, cost);
    }

    function cancel(uint256 id) external {
        Order storage o = orders[id];
        if (!o.open) revert NotOpen();
        if (msg.sender != o.seller) revert NotSeller();
        _close(id);
        stock.transfer(o.seller, o.amount);
        emit Cancelled(id);
    }

    function _close(uint256 id) internal {
        orders[id].open = false;
        uint256 n = _open.length;
        for (uint256 i; i < n; i++) {
            if (_open[i] == id) {
                _open[i] = _open[n - 1];
                _open.pop();
                return;
            }
        }
    }

    // ---- KarryrControl hooks

    function setSplitPaused(uint64 epoch, bool p) external {
        if (msg.sender != control) revert NotControl();
        paused = p;
        emit SplitPaused(epoch, p);
    }

    function applySplit(uint64, uint256 num, uint256 den) external {
        if (msg.sender != control) revert NotControl();
        for (uint256 i; i < _open.length; i++) {
            Order storage o = orders[_open[i]];
            o.amount = o.amount * num / den;
            o.limitPrice = o.limitPrice * den / num;
            emit Rescaled(_open[i], o.amount, o.limitPrice);
        }
    }
}
