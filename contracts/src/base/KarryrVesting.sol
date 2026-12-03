// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {KarryrStock} from "../shared/KarryrStock.sol";
import {CustodyLedger} from "./CustodyLedger.sol";

/// @title KarryrVesting — KARRYR Rights adapter: employee share grants with a cliff and linear vesting.
/// @notice Shares stay in this contract until released, but they are the grantee's: every share held for a grantee
///         (unvested, or vested and not yet released) earns the dividend for the grantee, never for this contract.
contract KarryrVesting is CustodyLedger {
    struct Grant {
        address grantee;
        uint128 totalRaw;
        uint128 releasedRaw;
        uint64 start;
        uint64 cliff; // seconds after start before anything vests
        uint64 duration; // seconds from start to fully vested
    }

    KarryrStock public immutable stock;
    address public immutable owner;
    Grant[] public grants;

    event Granted(uint256 indexed id, address indexed grantee, uint256 amountRaw, uint64 start, uint64 cliff, uint64 duration);
    event Released(uint256 indexed id, address indexed grantee, uint256 amountRaw);

    error NotOwner();
    error NotGrantee();
    error BadTerms();
    error NothingToRelease();

    constructor(KarryrStock stock_) {
        stock = stock_;
        owner = msg.sender;
    }

    function grantCount() external view returns (uint256) {
        return grants.length;
    }

    function grant(address grantee, uint256 amountRaw, uint64 start, uint64 cliff, uint64 duration)
        external
        returns (uint256 id)
    {
        if (msg.sender != owner) revert NotOwner();
        if (grantee == address(0) || amountRaw == 0 || duration == 0 || cliff > duration) revert BadTerms();
        stock.transferRawFrom(msg.sender, address(this), amountRaw);
        id = grants.length;
        grants.push(Grant(grantee, uint128(amountRaw), 0, start, cliff, duration));
        _setHeld(grantee, heldRaw[grantee] + amountRaw, KIND_VESTING);
        emit Granted(id, grantee, amountRaw, start, cliff, duration);
    }

    function vestedRaw(uint256 id) public view returns (uint256) {
        Grant storage g = grants[id];
        if (block.timestamp < g.start + g.cliff) return 0;
        uint256 elapsed = block.timestamp - g.start;
        if (elapsed >= g.duration) return g.totalRaw;
        return uint256(g.totalRaw) * elapsed / g.duration;
    }

    function release(uint256 id) external {
        Grant storage g = grants[id];
        if (msg.sender != g.grantee) revert NotGrantee();
        uint256 amt = vestedRaw(id) - g.releasedRaw;
        if (amt == 0) revert NothingToRelease();
        g.releasedRaw += uint128(amt);
        _setHeld(g.grantee, heldRaw[g.grantee] - amt, KIND_VESTING);
        stock.transferRaw(g.grantee, amt);
        emit Released(id, g.grantee, amt);
    }
}
