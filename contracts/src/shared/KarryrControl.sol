// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib/interfaces/IPayable.sol";
import {KarryrBridge} from "./KarryrBridge.sol";
import {KarryrPayout} from "./KarryrPayout.sol";
import {KarryrStock} from "./KarryrStock.sol";
import {ISplitTarget} from "../interfaces/ISplitTarget.sol";

interface IExDividend {
    function exDividendAdjust(uint256 actionId, uint256 amountPerShare) external;
    function continuityOk(uint256 num, uint256 den) external view returns (bool);
}

/// @title KarryrControl — the single callback receiver per chain.
/// @notice Every command carries a commandId; a repeated command is not re-executed but is acked again,
///         so a resend after a lost Ack still converges. A command whose target reverts is not acked.
///         Splits (KARRYR Sync) run per action in a fixed order: prepare (pause) -> commit (multiplier + rescale every
///         split target) -> resume. A step arriving out of order reverts (no Ack; the Register/Watchdog resend it
///         later), and once resumed a late prepare or commit can never re-pause or re-scale the chain.
contract KarryrControl is AbstractCallback {
    address public immutable owner;
    KarryrBridge public bridge;
    KarryrPayout public payout;

    mapping(bytes32 => bool) public executed;

    // ---- KARRYR Sync
    KarryrStock public stock;
    address[] public splitTargets; // lending (+ pool, orders, alerts on Base)
    IExDividend public exDivPool; // demo pool (Base); zero elsewhere
    bool public splitTargetsSet;
    mapping(uint256 => uint8) public splitStep; // 0 none, 1 prepared, 2 committed, 3 resumed
    uint8 public constant STEP_PREPARED = 1;
    uint8 public constant STEP_COMMITTED = 2;
    uint8 public constant STEP_RESUMED = 3;

    event Ack(bytes32 indexed commandId, uint256 indexed chainId);
    error NotExecuted(bytes32 commandId);

    error NotOwner();
    error AlreadySet();
    error StepOrder(uint256 actionId, uint8 step);
    error ContinuityFailed(uint256 actionId);

    mapping(uint256 => uint256[2]) public splitRatio; // committed num / den per action

    constructor(address proxy, address register) payable AbstractCallback(IPayable(payable(proxy)), register) {
        owner = msg.sender;
    }

    function setTargets(KarryrBridge bridge_, KarryrPayout payout_) external {
        if (msg.sender != owner) revert NotOwner();
        if (address(bridge) != address(0)) revert AlreadySet();
        bridge = bridge_;
        payout = payout_;
    }

    function bridgeMint(address rvm, bytes32 commandId, bytes32 transferId, address recipient, uint256 amountRaw)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        if (!executed[commandId]) {
            executed[commandId] = true;
            bridge.mint(rvm, transferId, recipient, amountRaw);
        }
        emit Ack(commandId, block.chainid);
    }

    /// @param fundData abi-encoded KarryrPayout.FundData, built by KarryrRegister at the cut.
    function dividendFund(address rvm, bytes32 commandId, bytes calldata fundData)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        if (!executed[commandId]) {
            executed[commandId] = true;
            payout.fundAndSet(rvm, fundData);
        }
        emit Ack(commandId, block.chainid);
    }

    /// @notice Pay-time command from KarryrRegister: pays every beneficiary of the action on this chain.
    function dividendPay(address rvm, bytes32 commandId, uint256 actionId)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        if (!executed[commandId]) {
            executed[commandId] = true;
            payout.payAll(actionId);
        }
        emit Ack(commandId, block.chainid);
    }

    function setSplitTargets(KarryrStock stock_, address[] calldata targets, IExDividend pool_) external {
        if (msg.sender != owner) revert NotOwner();
        if (splitTargetsSet) revert AlreadySet();
        splitTargetsSet = true;
        stock = stock_;
        splitTargets = targets;
        exDivPool = pool_;
    }

    function splitTargetCount() external view returns (uint256) {
        return splitTargets.length;
    }

    function splitPrepare(address rvm, bytes32 commandId, uint256 actionId)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        if (!executed[commandId]) {
            executed[commandId] = true;
            if (splitStep[actionId] != 0) revert StepOrder(actionId, splitStep[actionId]);
            splitStep[actionId] = STEP_PREPARED;
            _pauseAll(rvm, uint64(actionId), true);
        }
        emit Ack(commandId, block.chainid);
    }

    function splitCommit(address rvm, bytes32 commandId, uint256 actionId, uint256 num, uint256 den)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        if (!executed[commandId]) {
            executed[commandId] = true;
            if (splitStep[actionId] != STEP_PREPARED) revert StepOrder(actionId, splitStep[actionId]);
            splitStep[actionId] = STEP_COMMITTED;
            splitRatio[actionId] = [num, den];
            uint64 epoch = uint64(actionId);
            stock.setMultiplier(rvm, stock.multiplier() * num / den, epoch);
            for (uint256 i; i < splitTargets.length; i++) {
                ISplitTarget(splitTargets[i]).applySplit(epoch, num, den);
            }
        }
        emit Ack(commandId, block.chainid);
    }

    /// @notice Also the abort path: allowed from "none" or "prepared" (abort) and from "committed" (normal resume).
    function splitResume(address rvm, bytes32 commandId, uint256 actionId)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        if (!executed[commandId]) {
            executed[commandId] = true;
            if (splitStep[actionId] == STEP_RESUMED) revert StepOrder(actionId, STEP_RESUMED);
            // after a commit, reopen only if the reference price moved by exactly the split ratio (no Ack otherwise:
            // the chain stays restricted and the command is re-sent)
            if (splitStep[actionId] == STEP_COMMITTED && address(exDivPool) != address(0)) {
                uint256[2] memory r = splitRatio[actionId];
                if (!exDivPool.continuityOk(r[0], r[1])) revert ContinuityFailed(actionId);
            }
            splitStep[actionId] = STEP_RESUMED;
            _pauseAll(rvm, uint64(actionId), false);
        }
        emit Ack(commandId, block.chainid);
    }

    function exDividend(address rvm, bytes32 commandId, uint256 actionId, uint256 amountPerShare)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        if (!executed[commandId]) {
            executed[commandId] = true;
            if (address(exDivPool) != address(0)) exDivPool.exDividendAdjust(actionId, amountPerShare);
        }
        emit Ack(commandId, block.chainid);
    }

    function _pauseAll(address rvm, uint64 epoch, bool p) internal {
        stock.setPaused(rvm, epoch, p);
        for (uint256 i; i < splitTargets.length; i++) {
            ISplitTarget(splitTargets[i]).setSplitPaused(epoch, p);
        }
    }

    function coverDebt() external {
        _coverDebt();
    }

    /// @notice Permissionless: re-announces the Ack of a command this chain already executed, for a Register that
    ///         missed the original event (observed live: an Ack dropped while the Register was in debt left a split
    ///         committed on both chains but never resumed). Repeats are ignored by the Register (acked[commandId]).
    function reAck(bytes32 commandId) external {
        if (!executed[commandId]) revert NotExecuted(commandId);
        emit Ack(commandId, block.chainid);
    }
}
