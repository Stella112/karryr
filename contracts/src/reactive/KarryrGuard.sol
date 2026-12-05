// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib/base/AbstractReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// @title KarryrGuard — drain alarm across chains.
/// @notice Watches the dividend cash (kUSD) held by KarryrPayout on each chain. KarryrPayout announces every
///         payment with Paid(actionId, beneficiary, amount) immediately BEFORE moving the cash, in the same
///         transaction. So every legitimate outflow is explained by a Paid earlier in the same tx.
///         Rule 1 (unexplained outflow): a kUSD Transfer out of a watched holder with no Paid allowance left in that
///         transaction -> alarm.
///         Rule 2 (overpayment): the Paid total for an action on a chain exceeds what Funded set for it -> alarm.
///         On an alarm the Guard freezes the payouts on EVERY chain through KarryrGuardGate (one callback per chain),
///         so money on the chains the attacker has not reached yet stays put. It never moves anyone's funds: freezing
///         is the safe response (an automatic withdrawal could itself be triggered by an attacker).
///         Extra holders with no Paid events (e.g. a treasury vault) can be watched too: any outflow alarms.
///         Assumptions (documented): logs of one transaction are delivered in order; a Guard in debt misses events,
///         and a missed Paid makes the next outflow look unexplained — that fails safe (frozen, issuer releases).
contract KarryrGuard is AbstractReactive {
    uint256 internal constant T_TRANSFER = uint256(keccak256("Transfer(address,address,uint256)"));
    uint256 internal constant T_PAID = uint256(keccak256("Paid(uint256,address,uint256,uint256)"));
    uint256 internal constant T_FUNDED = uint256(keccak256("Funded(uint256,uint256,uint64,uint256)"));
    uint64 public constant FREEZE_GAS = 300_000; // the proxy forwards ~119k of a 300k limit (measured live)
    uint8 public constant RULE_UNEXPLAINED = 1;
    uint8 public constant RULE_OVERPAID = 2;

    struct Chain {
        uint256 id;
        address cash;
        address payout;
        address gate;
    }

    Chain public chainA;
    Chain public chainB;
    address public immutable extraHolder; // optional watched holder on chain A with no Paid events (0 = none)

    // per (chain, holder): the tx whose Paid allowance is open, and what is left of it
    mapping(uint256 => mapping(address => uint256)) public allowTx;
    mapping(uint256 => mapping(address => uint256)) public allowLeft;
    // per (chain, action): funded and paid totals
    mapping(uint256 => mapping(uint256 => uint256)) public funded;
    mapping(uint256 => mapping(uint256 => uint256)) public paidTotal;
    mapping(uint256 => bool) public alarmed; // per offending tx hash: one alarm per tx
    uint256 public alarms;

    event Watching(uint256 indexed chainId, address indexed holder);
    event Explained(uint256 indexed chainId, address indexed holder, uint256 amount);
    event Alarm(uint256 indexed chainId, address indexed holder, uint256 txHash, uint256 amount, uint8 rule);

    error UnknownLog();

    constructor(Chain memory a, Chain memory b, address extraHolder_) payable {
        chainA = a;
        chainB = b;
        extraHolder = extraHolder_;
        _watch(a, true);
        _watch(b, true);
        if (extraHolder_ != address(0)) {
            SYSTEM.subscribe(a.id, a.cash, T_TRANSFER, uint256(uint160(extraHolder_)), REACTIVE_IGNORE, REACTIVE_IGNORE);
            emit Watching(a.id, extraHolder_);
        }
    }

    function _watch(Chain memory c, bool withPayout) internal {
        SYSTEM.subscribe(c.id, c.cash, T_TRANSFER, uint256(uint160(c.payout)), REACTIVE_IGNORE, REACTIVE_IGNORE);
        if (withPayout) {
            SYSTEM.subscribe(c.id, c.payout, T_PAID, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
            SYSTEM.subscribe(c.id, c.payout, T_FUNDED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
        emit Watching(c.id, c.payout);
    }

    function react(LogRecord calldata log) external onlySystem {
        Chain memory c = log.chainId == chainA.id ? chainA : chainB;
        if (log.chainId != c.id) revert UnknownLog();
        if (log.contractAddress == c.payout && log.topic0 == T_PAID) {
            (uint256 amount,) = abi.decode(log.data, (uint256, uint256));
            _onPaid(c, log.topic1, amount, log.txHash);
        } else if (log.contractAddress == c.payout && log.topic0 == T_FUNDED) {
            (uint256 amount,,) = abi.decode(log.data, (uint256, uint64, uint256));
            funded[c.id][log.topic1] = amount;
        } else if (log.contractAddress == c.cash && log.topic0 == T_TRANSFER) {
            address from = address(uint160(log.topic1));
            if (from != c.payout && !(from == extraHolder && c.id == chainA.id)) revert UnknownLog();
            _onOutflow(c.id, from, abi.decode(log.data, (uint256)), log.txHash);
        } else {
            revert UnknownLog();
        }
    }

    function _onPaid(Chain memory c, uint256 actionId, uint256 amount, uint256 txHash) internal {
        if (allowTx[c.id][c.payout] != txHash) {
            allowTx[c.id][c.payout] = txHash;
            allowLeft[c.id][c.payout] = 0;
        }
        allowLeft[c.id][c.payout] += amount;
        uint256 p = paidTotal[c.id][actionId] + amount;
        paidTotal[c.id][actionId] = p;
        if (p > funded[c.id][actionId]) _alarm(c.id, c.payout, txHash, p - funded[c.id][actionId], RULE_OVERPAID);
    }

    function _onOutflow(uint256 chainId, address holder, uint256 amount, uint256 txHash) internal {
        if (allowTx[chainId][holder] == txHash && allowLeft[chainId][holder] >= amount) {
            allowLeft[chainId][holder] -= amount;
            emit Explained(chainId, holder, amount);
            return;
        }
        _alarm(chainId, holder, txHash, amount, RULE_UNEXPLAINED);
    }

    function _alarm(uint256 chainId, address holder, uint256 txHash, uint256 amount, uint8 rule) internal {
        alarms++;
        emit Alarm(chainId, holder, txHash, amount, rule);
        if (alarmed[txHash]) return;
        alarmed[txHash] = true;
        _freeze(chainA, chainId, holder, txHash, amount, rule);
        _freeze(chainB, chainId, holder, txHash, amount, rule);
    }

    function _freeze(Chain memory to, uint256 src, address holder, uint256 txHash, uint256 amount, uint8 rule) internal {
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: to.id,
                recipient: to.gate,
                gasLimit: FREEZE_GAS,
                payload: abi.encodeWithSignature(
                    "freeze(address,uint256,address,uint256,uint256,uint8)", address(0), src, holder, txHash, amount, rule
                )
            })
        );
    }
}
