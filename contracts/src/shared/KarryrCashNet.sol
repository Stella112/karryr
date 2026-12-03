// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib/interfaces/IPayable.sol";

/// @title KarryrCashNet — P2 cross-chain netting of dividend cash (one per chain).
/// @notice Lock-and-release against a pre-funded float: request() escrows kUSD here for a recipient on the other
///         chain. KarryrNetAgent (Lasna) gathers the requests of both directions over a window and sends each chain
///         one settle(): this chain pays its incoming recipients from its own balance (the escrow of its outgoing
///         requests + its float) and marks its outgoing requests settled. Only the NET difference draws on the
///         receiving chain's float; the gross amounts never cross. Requests in the opposite direction cancel out.
///         kUSD (v8) is mintable only by its deployer, so the float stands in for a mint/burn bridge.
contract KarryrCashNet is AbstractCallback {
    using SafeERC20 for IERC20;

    struct Req {
        address from;
        address to;
        uint128 amount;
        bool settled;
    }

    IERC20 public immutable cash;
    uint256 public immutable peerChain;
    Req[] public reqs;
    uint256 public escrowed; // outgoing requests not yet settled
    mapping(uint256 => bool) public batchDone;

    event CashRequested(uint256 indexed id, address indexed from, address indexed to, uint256 amount, uint256 dstChain);
    event BatchSettled(uint256 indexed batchId, uint256 outgoingSettled, uint256 incomingPaid, int256 floatDelta);

    error ZeroAmount();
    error BadRequest(uint256 id);
    error LengthMismatch();
    error InsufficientFloat(uint256 needed, uint256 available);

    constructor(address proxy, address agent, IERC20 cash_, uint256 peerChain_)
        payable
        AbstractCallback(IPayable(payable(proxy)), agent)
    {
        cash = cash_;
        peerChain = peerChain_;
    }

    function reqCount() external view returns (uint256) {
        return reqs.length;
    }

    /// @notice kUSD available for incoming payments beyond what is escrowed for unsettled outgoing requests.
    function float() public view returns (uint256) {
        return cash.balanceOf(address(this)) - escrowed;
    }

    function request(address to, uint256 amount) external returns (uint256 id) {
        if (amount == 0 || to == address(0)) revert ZeroAmount();
        cash.safeTransferFrom(msg.sender, address(this), amount);
        id = reqs.length;
        reqs.push(Req(msg.sender, to, uint128(amount), false));
        escrowed += amount;
        emit CashRequested(id, msg.sender, to, amount, peerChain);
    }

    /// @param outIds this chain's outgoing requests included in the batch
    /// @param tos / amounts incoming payments (the other chain's requests to recipients here)
    function settle(address rvm, uint256 batchId, uint256[] calldata outIds, address[] calldata tos, uint256[] calldata amounts)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        if (batchDone[batchId]) return; // a resend of a settled batch is a no-op
        if (tos.length != amounts.length) revert LengthMismatch();
        uint256 out;
        for (uint256 i; i < outIds.length; i++) {
            Req storage r = reqs[outIds[i]];
            if (r.settled || r.amount == 0) revert BadRequest(outIds[i]);
            r.settled = true;
            out += r.amount;
        }
        escrowed -= out; // the escrow of outgoing requests now belongs to this chain's float
        uint256 inc;
        for (uint256 i; i < amounts.length; i++) {
            inc += amounts[i];
        }
        uint256 avail = cash.balanceOf(address(this)) - escrowed;
        if (inc > avail) revert InsufficientFloat(inc, avail);
        batchDone[batchId] = true;
        for (uint256 i; i < tos.length; i++) {
            cash.safeTransfer(tos[i], amounts[i]);
        }
        emit BatchSettled(batchId, out, inc, int256(out) - int256(inc));
    }

    function coverDebt() external {
        _coverDebt();
    }
}
