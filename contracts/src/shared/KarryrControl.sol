// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib/interfaces/IPayable.sol";
import {KarryrBridge} from "./KarryrBridge.sol";

/// @title KarryrControl — the single callback receiver per chain.
/// @notice Every command carries a commandId; a repeated command is not re-executed but is acked again,
///         so a resend after a lost Ack still converges.
contract KarryrControl is AbstractCallback {
    address public immutable owner;
    KarryrBridge public bridge;

    mapping(bytes32 => bool) public executed;

    event Ack(bytes32 indexed commandId, uint256 indexed chainId);

    error NotOwner();
    error AlreadySet();

    constructor(address proxy, address register) payable AbstractCallback(IPayable(payable(proxy)), register) {
        owner = msg.sender;
    }

    function setTargets(KarryrBridge bridge_) external {
        if (msg.sender != owner) revert NotOwner();
        if (address(bridge) != address(0)) revert AlreadySet();
        bridge = bridge_;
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

    function coverDebt() external {
        _coverDebt();
    }
}
