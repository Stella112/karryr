// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib/interfaces/IPayable.sol";

/// @title KarryrGuardGate — the freeze switch for one chain's dividend money.
/// @notice KarryrGuard (Lasna) watches the dividend cash on every chain. When it sees money leave in a way the
///         accounting does not explain, it calls freeze() here on EVERY chain, so a drain found on one chain stops
///         payouts on the others before the attacker reaches them. KarryrPayout refuses to pay while frozen; the
///         cash stays where it is. Only the issuer (owner) can release, after review.
///         freeze() accepts only the Guard (Reactive callback sender) through the callback proxy.
contract KarryrGuardGate is AbstractCallback {
    address public immutable owner;
    bool public frozen;
    uint256 public frozenAt;
    uint256 public freezes; // how many alarms reached this chain (repeats while frozen are counted, not re-applied)

    /// @param srcChain chain where the anomaly was seen; holder the watched contract; txHash the offending tx;
    ///        amount the unexplained outflow; rule 1 = money left without a matching payment, 2 = paid more than funded.
    event Frozen(uint256 indexed srcChain, address indexed holder, uint256 txHash, uint256 amount, uint8 rule);
    event Released(address by);

    error NotOwner();

    constructor(address proxy, address guard) payable AbstractCallback(IPayable(payable(proxy)), guard) {
        owner = msg.sender;
    }

    function freeze(address rvm, uint256 srcChain, address holder, uint256 txHash, uint256 amount, uint8 rule)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        freezes++;
        if (!frozen) {
            frozen = true;
            frozenAt = block.timestamp;
        }
        emit Frozen(srcChain, holder, txHash, amount, rule);
    }

    /// @notice The issuer reopens payouts on this chain after checking what happened.
    function release() external {
        if (msg.sender != owner) revert NotOwner();
        frozen = false;
        emit Released(msg.sender);
    }

    function coverDebt() external {
        _coverDebt();
    }
}
