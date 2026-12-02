// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib/interfaces/IPayable.sol";
import {KarryrBridge} from "./KarryrBridge.sol";
import {KarryrPayout} from "./KarryrPayout.sol";

/// @title KarryrControl — the single callback receiver per chain.
/// @notice Every command carries a commandId; a repeated command is not re-executed but is acked again,
///         so a resend after a lost Ack still converges. A command whose target reverts is not acked.
contract KarryrControl is AbstractCallback {
    address public immutable owner;
    KarryrBridge public bridge;
    KarryrPayout public payout;

    mapping(bytes32 => bool) public executed;

    event Ack(bytes32 indexed commandId, uint256 indexed chainId);

    error NotOwner();
    error AlreadySet();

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

    function coverDebt() external {
        _coverDebt();
    }
}
