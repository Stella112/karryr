// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ISplitTarget} from "../interfaces/ISplitTarget.sol";

interface IPriceSource {
    function price() external view returns (uint256);
}

/// @title KarryrAlerts — DEMO price alerts on kAAPL (per-share thresholds against the demo pool price).
/// @notice On a split every active threshold is rescaled x den / num so an alert means the same thing after it.
///         check(id) is permissionless and emits Triggered once.
contract KarryrAlerts is ISplitTarget {
    uint256 public constant MAX_ACTIVE = 50;

    struct Alert {
        address user;
        uint256 threshold; // kUSD base units per 1e18 display share
        bool above;
        bool active;
    }

    IPriceSource public immutable pool;
    address public immutable owner;
    address public control;
    Alert[] public alerts;
    uint256[] internal _active;

    event AlertSet(uint256 indexed id, address indexed user, uint256 threshold, bool above);
    event Triggered(uint256 indexed id, address indexed user, uint256 price);
    event Rescaled(uint256 indexed id, uint256 threshold);

    error NotOwner();
    error NotControl();
    error AlreadySet();
    error TooMany();
    error NotActive();
    error NotCrossed();

    constructor(IPriceSource pool_) {
        pool = pool_;
        owner = msg.sender;
    }

    function setControl(address c) external {
        if (msg.sender != owner) revert NotOwner();
        if (control != address(0)) revert AlreadySet();
        control = c;
    }

    function activeCount() external view returns (uint256) {
        return _active.length;
    }

    function set(uint256 threshold, bool above) external returns (uint256 id) {
        if (_active.length >= MAX_ACTIVE) revert TooMany();
        id = alerts.length;
        alerts.push(Alert(msg.sender, threshold, above, true));
        _active.push(id);
        emit AlertSet(id, msg.sender, threshold, above);
    }

    function check(uint256 id) external {
        Alert storage a = alerts[id];
        if (!a.active) revert NotActive();
        uint256 p = pool.price();
        if (a.above ? p < a.threshold : p > a.threshold) revert NotCrossed();
        a.active = false;
        uint256 n = _active.length;
        for (uint256 i; i < n; i++) {
            if (_active[i] == id) {
                _active[i] = _active[n - 1];
                _active.pop();
                break;
            }
        }
        emit Triggered(id, a.user, p);
    }

    function setSplitPaused(uint64, bool) external view {
        if (msg.sender != control) revert NotControl();
    }

    function applySplit(uint64, uint256 num, uint256 den) external {
        if (msg.sender != control) revert NotControl();
        for (uint256 i; i < _active.length; i++) {
            Alert storage a = alerts[_active[i]];
            a.threshold = a.threshold * den / num;
            emit Rescaled(_active[i], a.threshold);
        }
    }
}
