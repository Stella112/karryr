// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {KarryrStock} from "./KarryrStock.sol";
import {ISplitTarget} from "../interfaces/ISplitTarget.sol";

/// @title KarryrOptions — DEMO covered call options on kAAPL, rescaled on a split.
/// @notice A writer escrows the shares and sets a strike and expiry; the holder (transferable) may exercise before
///         expiry by paying amount x strike in kUSD. On a split (KarryrControl.splitCommit) every live option is
///         rescaled so its economics are unchanged: amount x num / den, strike x den / num. Writing and exercising
///         pause between prepare and resume; reclaiming an expired option stays open.
contract KarryrOptions is ISplitTarget {
    using SafeERC20 for IERC20;

    uint256 public constant MAX_LIVE = 50; // bounds the rescale loop

    struct Option {
        address writer;
        address holder;
        uint256 amount; // display shares
        uint256 strike; // kUSD base units per 1e18 display share
        uint64 expiry;
        bool live;
    }

    KarryrStock public immutable stock;
    IERC20 public immutable cash;
    address public immutable owner;
    address public control;
    bool public paused;
    Option[] public options;
    uint256[] internal _live;

    event Written(uint256 indexed id, address indexed writer, address indexed holder, uint256 amount, uint256 strike, uint64 expiry);
    event Transferred(uint256 indexed id, address indexed to);
    event Exercised(uint256 indexed id, address indexed holder, uint256 amount, uint256 paid);
    event Reclaimed(uint256 indexed id);
    event Rescaled(uint256 indexed id, uint256 amount, uint256 strike);
    event SplitPaused(uint64 indexed epoch, bool paused);

    error NotOwner();
    error NotControl();
    error AlreadySet();
    error IsPaused();
    error NotLive();
    error NotHolder();
    error Expired();
    error NotExpired();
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

    function liveCount() external view returns (uint256) {
        return _live.length;
    }

    function write(address holder, uint256 amount, uint256 strike, uint64 expiry) external returns (uint256 id) {
        if (paused) revert IsPaused();
        if (_live.length >= MAX_LIVE) revert TooMany();
        stock.transferFrom(msg.sender, address(this), amount);
        id = options.length;
        options.push(Option(msg.sender, holder, amount, strike, expiry, true));
        _live.push(id);
        emit Written(id, msg.sender, holder, amount, strike, expiry);
    }

    function transfer(uint256 id, address to) external {
        Option storage o = options[id];
        if (msg.sender != o.holder) revert NotHolder();
        o.holder = to;
        emit Transferred(id, to);
    }

    function exercise(uint256 id) external {
        if (paused) revert IsPaused();
        Option storage o = options[id];
        if (!o.live) revert NotLive();
        if (msg.sender != o.holder) revert NotHolder();
        if (block.timestamp > o.expiry) revert Expired();
        _close(id);
        uint256 pay = o.amount * o.strike / 1e18;
        cash.safeTransferFrom(msg.sender, o.writer, pay);
        stock.transfer(msg.sender, o.amount);
        emit Exercised(id, msg.sender, o.amount, pay);
    }

    function reclaim(uint256 id) external {
        Option storage o = options[id];
        if (!o.live) revert NotLive();
        if (block.timestamp <= o.expiry) revert NotExpired();
        _close(id);
        stock.transfer(o.writer, o.amount);
        emit Reclaimed(id);
    }

    function _close(uint256 id) internal {
        options[id].live = false;
        uint256 n = _live.length;
        for (uint256 i; i < n; i++) {
            if (_live[i] == id) {
                _live[i] = _live[n - 1];
                _live.pop();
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
        for (uint256 i; i < _live.length; i++) {
            Option storage o = options[_live[i]];
            o.amount = o.amount * num / den;
            o.strike = o.strike * den / num;
            emit Rescaled(_live[i], o.amount, o.strike);
        }
    }
}
