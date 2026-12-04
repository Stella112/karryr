// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib/base/AbstractReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// @title KarryrMandateAgent — runs cross-chain mandates with no keeper.
/// @notice State per reference: RESERVED (source relay holds the entitlement) -> DESTINATION FUNDED (execute sent
///         to the inbox, paid from its float) -> EXECUTED (inbox confirmed) -> CONSUMED (relay confirmed), or
///         -> VOIDING -> CANCELLED (paid to the holder's wallet on the source chain) if the destination never
///         executes after MAX_ATTEMPTS. Each step is re-sent with stepped gas until confirmed. A cancellation is
///         only sent after the destination confirmed the void, so a reference is never paid twice.
contract KarryrMandateAgent is AbstractReactive {
    address internal constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;
    uint256 internal constant T_RESERVED = uint256(keccak256("Reserved(bytes32,uint256,address,uint256,uint256)"));
    uint256 internal constant T_CONSUMED = uint256(keccak256("Consumed(bytes32,address,uint256)"));
    uint256 internal constant T_CANCELLED = uint256(keccak256("Cancelled(bytes32,address,uint256)"));
    uint256 internal constant T_EXECUTED = uint256(keccak256("Executed(bytes32,address,uint256)"));
    uint256 internal constant T_VOIDED = uint256(keccak256("Voided(bytes32)"));

    uint8 public constant RESERVED = 1;
    uint8 public constant FUNDING = 2; // execute requested at the destination
    uint8 public constant EXECUTED = 3; // consume requested at the source
    uint8 public constant CONSUMED = 4;
    uint8 public constant VOIDING = 5; // void requested at the destination
    uint8 public constant CANCELLING = 6; // cancel requested at the source
    uint8 public constant CANCELLED = 7;

    uint256 public constant RESEND_AFTER = 90;
    uint8 public constant MAX_ATTEMPTS = 3;
    uint64 public constant GAS = 1_500_000; // execute runs the Aave repay / reinvest legs
    uint256 public constant MAX_PER_TICK = 6;

    struct Ref {
        address holder;
        uint128 amount;
        uint8 state;
        uint8 attempts;
        uint64 sentAt;
    }

    uint256 public immutable srcChain;
    address public immutable relay;
    uint256 public immutable dstChain;
    address public immutable inbox;
    mapping(bytes32 => Ref) public refs;
    bytes32[] public open;
    bool public cronOn;

    event StepSent(bytes32 indexed ref, uint8 state, uint8 attempt, uint64 gasLimit);
    event StateChanged(bytes32 indexed ref, uint8 state);
    event CronSet(bool on);

    error UnknownLog();

    constructor(uint256 srcChain_, address relay_, uint256 dstChain_, address inbox_) payable {
        srcChain = srcChain_;
        relay = relay_;
        dstChain = dstChain_;
        inbox = inbox_;
        SYSTEM.subscribe(srcChain_, relay_, T_RESERVED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(srcChain_, relay_, T_CONSUMED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(srcChain_, relay_, T_CANCELLED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(dstChain_, inbox_, T_EXECUTED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(dstChain_, inbox_, T_VOIDED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function openCount() external view returns (uint256) {
        return open.length;
    }

    function react(LogRecord calldata log) external onlySystem {
        if (log.contractAddress == CRON_EMITTER && log.topic0 == CRON10) {
            _tick();
        } else if (log.chainId == srcChain && log.contractAddress == relay) {
            bytes32 ref = bytes32(log.topic1);
            Ref storage r = refs[ref];
            if (log.topic0 == T_RESERVED) {
                if (r.state != 0) return;
                (uint256 amount,) = abi.decode(log.data, (uint256, uint256));
                refs[ref] = Ref(address(uint160(log.topic3)), uint128(amount), RESERVED, 0, 0);
                open.push(ref);
                _step(ref, FUNDING);
            } else if (log.topic0 == T_CONSUMED) {
                if (r.state == EXECUTED) _set(ref, CONSUMED);
            } else if (log.topic0 == T_CANCELLED) {
                if (r.state == CANCELLING) _set(ref, CANCELLED);
            } else {
                revert UnknownLog();
            }
        } else if (log.chainId == dstChain && log.contractAddress == inbox) {
            bytes32 ref = bytes32(log.topic1);
            uint8 st = refs[ref].state;
            if (log.topic0 == T_EXECUTED) {
                if (st == FUNDING || st == VOIDING) _step(ref, EXECUTED); // executed (possibly late): consume
            } else if (log.topic0 == T_VOIDED) {
                if (st == VOIDING) _step(ref, CANCELLING);
            } else {
                revert UnknownLog();
            }
        } else {
            revert UnknownLog();
        }
        _syncCron();
    }

    function _set(bytes32 ref, uint8 st) internal {
        refs[ref].state = st;
        emit StateChanged(ref, st);
    }

    function _step(bytes32 ref, uint8 st) internal {
        Ref storage r = refs[ref];
        r.state = st;
        r.attempts = 0;
        emit StateChanged(ref, st);
        _send(ref);
    }

    function _send(bytes32 ref) internal {
        Ref storage r = refs[ref];
        r.attempts++;
        r.sentAt = uint64(block.timestamp);
        uint64 g = GAS * (uint64(r.attempts) + 1) / 2;
        uint256 chain;
        address to;
        bytes memory payload;
        if (r.state == FUNDING) {
            (chain, to) = (dstChain, inbox);
            payload = abi.encodeWithSignature("execute(address,bytes32,address,uint256)", address(0), ref, r.holder, uint256(r.amount));
        } else if (r.state == EXECUTED) {
            (chain, to) = (srcChain, relay);
            payload = abi.encodeWithSignature("consume(address,bytes32)", address(0), ref);
        } else if (r.state == VOIDING) {
            (chain, to) = (dstChain, inbox);
            payload = abi.encodeWithSignature("void(address,bytes32)", address(0), ref);
        } else {
            (chain, to) = (srcChain, relay);
            payload = abi.encodeWithSignature("cancel(address,bytes32)", address(0), ref);
        }
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({chainId: chain, recipient: to, gasLimit: g, payload: payload})
        );
        emit StepSent(ref, r.state, r.attempts, g);
    }

    function _tick() internal {
        uint256 i;
        uint256 seen;
        while (i < open.length && seen < MAX_PER_TICK) {
            bytes32 ref = open[i];
            Ref storage r = refs[ref];
            seen++;
            if (r.state == CONSUMED || r.state == CANCELLED) {
                open[i] = open[open.length - 1];
                open.pop();
                continue;
            }
            if (block.timestamp >= r.sentAt + RESEND_AFTER) {
                if (r.state == FUNDING && r.attempts >= MAX_ATTEMPTS) _step(ref, VOIDING); // give up on the destination
                else _send(ref); // every other step is re-sent until confirmed
            }
            i++;
        }
    }

    function _syncCron() internal {
        bool need = open.length != 0;
        if (need == cronOn) return;
        cronOn = need;
        if (need) SYSTEM.subscribe(block.chainid, CRON_EMITTER, CRON10, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        else SYSTEM.unsubscribe(block.chainid, CRON_EMITTER, CRON10, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit CronSet(need);
    }

    function coverDebt() external {
        _coverDebt();
    }
}
