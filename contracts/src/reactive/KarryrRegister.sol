// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib/base/AbstractReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// @title KarryrRegister — the official cross-chain record (Phase 1: supply + in-transit mirror, delayed bridge mints).
/// @notice Supply and in-transit are mirrored only from Issued / BridgeBurn / BridgeMint, so each reaction moves the
///         ledger atomically. Values are signed so that out-of-order or missing events surface as a failed invariant
///         instead of a reverted (and therefore lost) reaction.
contract KarryrRegister is AbstractReactive {
    // Cron: https://dev.reactive.network/reactive-contracts, verified on Lasna 2026-11-30 (docs/VERIFIED_ADDRESSES.md)
    address internal constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;

    uint256 internal constant T_ISSUED = uint256(keccak256("Issued(address,uint256)"));
    uint256 internal constant T_BURN =
        uint256(keccak256("BridgeBurn(bytes32,address,address,uint256,uint256,uint256,uint256)"));
    uint256 internal constant T_MINT = uint256(keccak256("BridgeMint(bytes32,address,uint256,uint256)"));
    uint256 internal constant T_ACK = uint256(keccak256("Ack(bytes32,uint256)"));

    uint64 public constant MINT_GAS = 300_000;
    /// @dev 6 x (register work + ~45k measured live per requestCallback) keeps a tick well under the 700k budget.
    uint256 public constant MAX_PER_TICK = 6;

    struct ChainCfg {
        address stock;
        address bridge;
        address control;
    }

    struct Xfer {
        uint256 srcChainId;
        uint256 dstChainId;
        address recipient;
        uint256 amountRaw;
        uint256 burnTime;
        bool burnSeen;
        bool mintSeen;
        bool requested;
    }

    uint256 public immutable chainA; // Base Sepolia
    uint256 public immutable chainB; // Unichain Sepolia
    uint256 public immutable delay;
    mapping(uint256 => ChainCfg) public cfg;

    mapping(uint256 => int256) public supply;
    int256 public inTransit;
    int256 public totalIssued;

    mapping(bytes32 => Xfer) public xfers;
    bytes32[] public queue;
    uint256 public cursor;
    bool public cronOn;

    mapping(bytes32 => bool) public seenLog;
    mapping(bytes32 => bool) public acked;

    event Invariant(
        uint256 indexed actionId, int256 supplyBase, int256 supplyUni, int256 inTransit, int256 total, bool holds
    );
    event TransferQueued(bytes32 indexed transferId, uint256 dueTime);
    event MintRequested(bytes32 indexed transferId, bytes32 indexed commandId, uint256 dstChainId);
    event CommandAcked(bytes32 indexed commandId, uint256 indexed chainId);
    event CronSet(bool on);

    error UnknownLog();

    constructor(uint256 chainA_, ChainCfg memory a, uint256 chainB_, ChainCfg memory b, uint256 delay_) payable {
        chainA = chainA_;
        chainB = chainB_;
        delay = delay_;
        cfg[chainA_] = a;
        cfg[chainB_] = b;
        _subscribeChain(chainA_, a);
        _subscribeChain(chainB_, b);
    }

    function _subscribeChain(uint256 chainId, ChainCfg memory c) internal {
        SYSTEM.subscribe(chainId, c.stock, T_ISSUED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.bridge, T_BURN, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.bridge, T_MINT, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.control, T_ACK, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    // ------------------------------------------------------------------ react

    function react(LogRecord calldata log) external onlySystem {
        if (log.contractAddress == CRON_EMITTER && log.topic0 == CRON10) {
            _onCron();
            return;
        }
        ChainCfg memory c = cfg[log.chainId];
        if (c.stock == address(0)) revert UnknownLog();

        if (log.contractAddress == c.stock && log.topic0 == T_ISSUED) _onIssued(log);
        else if (log.contractAddress == c.bridge && log.topic0 == T_BURN) _onBurn(log);
        else if (log.contractAddress == c.bridge && log.topic0 == T_MINT) _onMint(log);
        else if (log.contractAddress == c.control && log.topic0 == T_ACK) _onAck(log);
        else revert UnknownLog();
    }

    function _onIssued(LogRecord calldata log) internal {
        bytes32 key = keccak256(abi.encode(log.chainId, log.txHash, log.logIndex));
        if (seenLog[key]) return;
        seenLog[key] = true;
        int256 amt = _i(abi.decode(log.data, (uint256)));
        supply[log.chainId] += amt;
        totalIssued += amt;
        _emitInvariant();
    }

    function _onBurn(LogRecord calldata log) internal {
        bytes32 id = bytes32(log.topic1);
        Xfer storage x = xfers[id];
        if (x.burnSeen) return;
        (uint256 amountRaw, uint256 src, uint256 dst, uint256 burnTime) =
            abi.decode(log.data, (uint256, uint256, uint256, uint256));
        if (src != log.chainId || cfg[dst].stock == address(0) || dst == src) revert UnknownLog();
        x.burnSeen = true;
        x.srcChainId = src;
        x.dstChainId = dst;
        x.recipient = address(uint160(log.topic3));
        x.amountRaw = amountRaw;
        x.burnTime = burnTime;
        supply[src] -= _i(amountRaw);
        inTransit += _i(amountRaw);
        if (!x.mintSeen) {
            queue.push(id);
            emit TransferQueued(id, burnTime + delay);
            _setCron(true);
        }
        _emitInvariant();
    }

    function _onMint(LogRecord calldata log) internal {
        bytes32 id = bytes32(log.topic1);
        Xfer storage x = xfers[id];
        if (x.mintSeen) return;
        (uint256 amountRaw,) = abi.decode(log.data, (uint256, uint256));
        x.mintSeen = true;
        supply[log.chainId] += _i(amountRaw);
        inTransit -= _i(amountRaw);
        _emitInvariant();
    }

    function _onAck(LogRecord calldata log) internal {
        bytes32 commandId = bytes32(log.topic1);
        if (acked[commandId]) return;
        acked[commandId] = true;
        emit CommandAcked(commandId, log.topic2);
    }

    function _onCron() internal {
        uint256 n = queue.length;
        uint256 i = cursor;
        uint256 sent;
        while (i < n && sent < MAX_PER_TICK) {
            bytes32 id = queue[i];
            Xfer storage x = xfers[id];
            if (x.requested || x.mintSeen) {
                i++;
                continue;
            }
            if (block.timestamp < x.burnTime + delay) break;
            x.requested = true;
            bytes32 commandId = mintCommandId(id);
            SYSTEM.requestCallbackV_1_0(
                ISystemContract.CallbackConfiguration_V_1_0({
                    chainId: x.dstChainId,
                    recipient: cfg[x.dstChainId].control,
                    gasLimit: MINT_GAS,
                    payload: abi.encodeWithSignature(
                        "bridgeMint(address,bytes32,bytes32,address,uint256)",
                        address(0),
                        commandId,
                        id,
                        x.recipient,
                        x.amountRaw
                    )
                })
            );
            emit MintRequested(id, commandId, x.dstChainId);
            sent++;
            i++;
        }
        cursor = i;
        if (i == n) _setCron(false);
    }

    // ------------------------------------------------------------------ helpers

    function mintCommandId(bytes32 transferId) public pure returns (bytes32) {
        return keccak256(abi.encode("MINT", transferId));
    }

    /// @notice Conservation alone cannot catch a missed Issued event (it cancels out), so every term must also be >= 0.
    function invariantHolds() public view returns (bool) {
        int256 sA = supply[chainA];
        int256 sB = supply[chainB];
        return sA >= 0 && sB >= 0 && inTransit >= 0 && sA + sB + inTransit == totalIssued;
    }

    function queueLength() external view returns (uint256) {
        return queue.length;
    }

    function _emitInvariant() internal {
        emit Invariant(0, supply[chainA], supply[chainB], inTransit, totalIssued, invariantHolds());
    }

    function _setCron(bool on) internal {
        if (on == cronOn) return;
        cronOn = on;
        if (on) SYSTEM.subscribe(block.chainid, CRON_EMITTER, CRON10, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        else SYSTEM.unsubscribe(block.chainid, CRON_EMITTER, CRON10, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit CronSet(on);
    }

    function _i(uint256 v) internal pure returns (int256) {
        return int256(v);
    }

    function coverDebt() external {
        _coverDebt();
    }
}
