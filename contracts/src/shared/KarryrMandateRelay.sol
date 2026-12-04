// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib/interfaces/IPayable.sol";

/// @title KarryrMandateRelay — the source side of a cross-chain mandate (e.g. a dividend on Unichain that repays
///        Aave debt on Base).
/// @notice A holder opts in here. When KarryrPayout pays an opted-in holder it moves the cash into this relay and
///         calls reserve(): the entitlement is RESERVED — it can no longer be claimed locally. KarryrMandateAgent on
///         Lasna then has KarryrMandateInbox on the other chain execute the mandate from its float (DESTINATION
///         FUNDED -> EXECUTED). On the inbox's Executed event the agent calls consume() here (CONFIRMED -> CONSUMED):
///         the reserved cash joins this chain's float, balancing the inbox's float on the other chain (netting:
///         only the difference ever needs to move). If the destination never executes, the agent voids the
///         reference on the destination first and only then calls cancel() here, which pays the holder's wallet on
///         this chain. A reference is paid exactly once: consumed or cancelled, never both.
contract KarryrMandateRelay is AbstractCallback {
    using SafeERC20 for IERC20;

    uint8 public constant RESERVED = 1;
    uint8 public constant CONSUMED = 2;
    uint8 public constant CANCELLED = 3;

    struct Rec {
        address holder;
        uint128 amount;
        uint8 state;
    }

    IERC20 public immutable cash;
    address public immutable payout;
    uint256 public immutable destChain;
    mapping(address => bool) public remote; // opted in by the holder
    mapping(bytes32 => Rec) public recs;
    uint256 public reservedTotal;

    event RemoteMandate(address indexed holder, bool on);
    event Reserved(bytes32 indexed ref, uint256 indexed actionId, address indexed holder, uint256 amount, uint256 destChain);
    event Consumed(bytes32 indexed ref, address indexed holder, uint256 amount);
    event Cancelled(bytes32 indexed ref, address indexed holder, uint256 amount);

    error NotPayout();
    error BadState(bytes32 ref, uint8 state);

    constructor(address proxy, address agent, IERC20 cash_, address payout_, uint256 destChain_)
        payable
        AbstractCallback(IPayable(payable(proxy)), agent)
    {
        cash = cash_;
        payout = payout_;
        destChain = destChain_;
    }

    function setRemote(bool on) external {
        remote[msg.sender] = on;
        emit RemoteMandate(msg.sender, on);
    }

    function refOf(uint256 actionId, address holder) public view returns (bytes32) {
        return keccak256(abi.encode(block.chainid, actionId, holder));
    }

    /// @notice KarryrPayout transferred `amount` here for `holder`'s entitlement on `actionId`.
    function reserve(uint256 actionId, address holder, uint256 amount) external returns (bytes32 ref) {
        if (msg.sender != payout) revert NotPayout();
        ref = refOf(actionId, holder);
        recs[ref] = Rec(holder, uint128(amount), RESERVED);
        reservedTotal += amount;
        emit Reserved(ref, actionId, holder, amount, destChain);
    }

    function consume(address rvm, bytes32 ref) external onlyServiceProvider onlyCallbackSender(rvm) {
        Rec storage r = recs[ref];
        if (r.state == CONSUMED) return;
        if (r.state != RESERVED) revert BadState(ref, r.state);
        r.state = CONSUMED;
        reservedTotal -= r.amount;
        emit Consumed(ref, r.holder, r.amount);
    }

    function cancel(address rvm, bytes32 ref) external onlyServiceProvider onlyCallbackSender(rvm) {
        Rec storage r = recs[ref];
        if (r.state == CANCELLED) return;
        if (r.state != RESERVED) revert BadState(ref, r.state);
        r.state = CANCELLED;
        reservedTotal -= r.amount;
        cash.safeTransfer(r.holder, r.amount);
        emit Cancelled(ref, r.holder, r.amount);
    }

    /// @notice Cash held here beyond what is reserved: the relay's share of the cross-chain float.
    function float() external view returns (uint256) {
        return cash.balanceOf(address(this)) - reservedTotal;
    }

    function coverDebt() external {
        _coverDebt();
    }
}
