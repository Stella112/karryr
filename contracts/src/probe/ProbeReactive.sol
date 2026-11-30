// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib/base/AbstractReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// Phase 0 probe: reactive contract on Lasna.
contract ProbeReactive is AbstractReactive {
    uint256 public constant PING_TOPIC = uint256(keccak256("Ping(uint256,uint256,uint256)"));

    uint256 public immutable originChainId;
    address public immutable origin;
    uint256 public immutable destChainId;
    address public immutable dest;

    uint256 public reactions;
    uint256 public selfPongs;

    event Reacted(uint256 indexed id, uint256 mode, uint256 gasLimit, uint256 originTx);
    event SelfPong(uint256 indexed id, address indexed caller, address rvmSender);

    constructor(uint256 originChainId_, address origin_, uint256 destChainId_, address dest_) payable {
        originChainId = originChainId_;
        origin = origin_;
        destChainId = destChainId_;
        dest = dest_;
        SYSTEM.subscribe(originChainId_, origin_, PING_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function react(LogRecord calldata log) external onlySystem {
        require(log.chainId == originChainId && log.contractAddress == origin && log.topic0 == PING_TOPIC, "bad log");
        reactions++;
        uint256 id = log.topic1;
        uint256 mode = log.topic2;
        uint64 gasLimit = uint64(log.topic3);
        emit Reacted(id, mode, gasLimit, log.txHash);
        bool self = mode == 1;
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: self ? block.chainid : destChainId,
                recipient: self ? address(this) : dest,
                gasLimit: gasLimit,
                payload: self
                    ? abi.encodeWithSignature("selfPong(address,uint256)", address(0), id)
                    : abi.encodeWithSignature("pong(address,uint256)", address(0), id)
            })
        );
    }

    /// Unguarded on purpose: the probe records who delivers a self-callback.
    function selfPong(address rvmSender, uint256 id) external {
        selfPongs++;
        emit SelfPong(id, msg.sender, rvmSender);
    }

    function coverDebt() external {
        _coverDebt();
    }
}
