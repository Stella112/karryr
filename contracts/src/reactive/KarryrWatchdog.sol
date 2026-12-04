// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib/base/AbstractReactive.sol";

interface IRegisterResend {
    function resend(uint8 kind, bytes32 ref, uint256 chainId, uint64 gasLimit) external returns (bool);
    function acked(bytes32 commandId) external view returns (bool);
    function baseGas(uint8 kind) external view returns (uint64);
}

/// @title KarryrWatchdog — the second reactive contract: recovers commands whose callback never confirmed.
/// @notice Callback delivery is not guaranteed. Every Register command has an id and an Ack. The watchdog follows
///         the Register's MintRequested / FundRequested / PayRequested events on Lasna and both chains' Ack events.
///         A command not acked within ACK_TIMEOUT is re-sent through KarryrRegister.resend (the destinations accept
///         only the Register as callback sender) with a stepped gas limit — base, 1.5 x base, 2 x base (the brief's
///         300k -> 450k -> 600k applied to each command's own base). At most MAX_ATTEMPTS attempts including the
///         original; then Stuck(commandId) and the action is left unopened. Cron10 is subscribed only while
///         commands are pending. At most MAX_PER_TICK commands are examined per tick (round-robin cursor); a fund
///         resend (payload rebuilt from the snapshot) counts as FUND_COST of the per-tick budget.
///         No double execution: the commandId is unchanged and KarryrControl executes each id once.
contract KarryrWatchdog is AbstractReactive {
    address internal constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;
    uint256 internal constant CRON100 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    uint256 internal constant T_MINTREQ = uint256(keccak256("MintRequested(bytes32,bytes32,uint256)"));
    uint256 internal constant T_FUNDREQ = uint256(keccak256("FundRequested(uint256,bytes32,uint256)"));
    uint256 internal constant T_PAYREQ = uint256(keccak256("PayRequested(uint256,bytes32,uint256)"));
    uint256 internal constant T_SPLITREQ = uint256(keccak256("SplitRequested(uint256,bytes32,uint256)"));
    uint256 internal constant T_EXDIVREQ = uint256(keccak256("ExDividendRequested(uint256,bytes32,uint256)"));
    uint256 internal constant T_ACK = uint256(keccak256("Ack(bytes32,uint256)"));

    uint8 public constant KIND_MINT = 1;
    uint8 public constant KIND_FUND = 2;
    uint8 public constant KIND_PAY = 3;
    uint8 public constant KIND_SPLIT = 4;
    uint8 public constant KIND_EXDIV = 5;
    uint256 public constant ACK_TIMEOUT = 90;
    uint8 public constant MAX_ATTEMPTS = 3;
    uint256 public constant MAX_PER_TICK = 8;
    uint256 public constant TICK_BUDGET = 8; // mint / pay resend = 1, fund resend = FUND_COST
    uint256 public constant FUND_COST = 4;
    uint64 public constant MAX_GAS = 10_000_000; // largest callback limit accepted in the Phase 0 probe

    struct Cmd {
        uint8 kind;
        uint8 attempts;
        uint64 deadline;
        uint64 chainId;
        bytes32 ref;
    }

    IRegisterResend public immutable register;
    uint256 public immutable lasna;
    mapping(bytes32 => Cmd) public cmds;
    mapping(bytes32 => bool) public acked;
    mapping(bytes32 => bool) public closed; // acked, stuck or no longer resendable
    bytes32[] public pending;
    uint256 public cursor;
    bool public cronOn;

    event Tracked(bytes32 indexed commandId, uint8 kind, uint256 chainId, uint256 deadline);
    event Resend(bytes32 indexed commandId, uint8 attempt, uint64 gasLimit);
    event Confirmed(bytes32 indexed commandId, uint8 attempts);
    event Stuck(bytes32 indexed commandId);
    event CronSet(bool on);
    /// @notice Funding monitor: the Register owes the system contract, so Reactive is dropping its events from now
    ///         on. OutageEnded gives the exact window to recover (replay / resync) once it is funded again.
    event FundingAlarm(address indexed reactiveContract, uint256 debt, uint256 since);
    event OutageEnded(address indexed reactiveContract, uint256 from, uint256 to);

    uint256 public outageSince;

    error UnknownLog();

    constructor(address register_, uint256 chainA, address controlA, uint256 chainB, address controlB) payable {
        register = IRegisterResend(register_);
        lasna = block.chainid;
        SYSTEM.subscribe(block.chainid, register_, T_MINTREQ, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(block.chainid, register_, T_FUNDREQ, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(block.chainid, register_, T_PAYREQ, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(block.chainid, register_, T_SPLITREQ, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(block.chainid, register_, T_EXDIVREQ, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainA, controlA, T_ACK, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainB, controlB, T_ACK, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        // funding monitor: a slow tick is always on (Cron10 is added only while commands are pending)
        SYSTEM.subscribe(block.chainid, CRON_EMITTER, CRON100, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function react(LogRecord calldata log) external onlySystem {
        if (log.contractAddress == CRON_EMITTER && (log.topic0 == CRON10 || log.topic0 == CRON100)) {
            _checkFunding();
            if (log.topic0 == CRON10) _tick();
        } else if (log.topic0 == T_ACK) {
            _onAck(bytes32(log.topic1));
        } else if (log.chainId == lasna && log.contractAddress == address(register)) {
            uint256 chainId = abi.decode(log.data, (uint256));
            if (log.topic0 == T_MINTREQ) _track(bytes32(log.topic2), KIND_MINT, bytes32(log.topic1), chainId);
            else if (log.topic0 == T_FUNDREQ) _track(bytes32(log.topic2), KIND_FUND, bytes32(log.topic1), chainId);
            else if (log.topic0 == T_PAYREQ) _track(bytes32(log.topic2), KIND_PAY, bytes32(log.topic1), chainId);
            else if (log.topic0 == T_SPLITREQ) _track(bytes32(log.topic2), KIND_SPLIT, bytes32(log.topic1), chainId);
            else if (log.topic0 == T_EXDIVREQ) _track(bytes32(log.topic2), KIND_EXDIV, bytes32(log.topic1), chainId);
            else revert UnknownLog();
        } else {
            revert UnknownLog();
        }
        _syncCron();
    }

    function _track(bytes32 id, uint8 kind, bytes32 ref, uint256 chainId) internal {
        if (cmds[id].kind != 0 || acked[id]) return; // already tracked, or its Ack arrived first
        uint64 deadline = uint64(block.timestamp + ACK_TIMEOUT);
        cmds[id] = Cmd(kind, 1, deadline, uint64(chainId), ref);
        pending.push(id);
        emit Tracked(id, kind, chainId, deadline);
    }

    function _onAck(bytes32 id) internal {
        if (acked[id]) return;
        acked[id] = true;
        if (cmds[id].kind != 0 && !closed[id]) {
            closed[id] = true;
            emit Confirmed(id, cmds[id].attempts);
        }
    }

    function _tick() internal {
        uint256 budget = TICK_BUDGET;
        uint256 seen;
        uint256 i = cursor;
        while (pending.length != 0 && seen < MAX_PER_TICK) {
            if (i >= pending.length) i = 0;
            bytes32 id = pending[i];
            seen++;
            if (closed[id]) {
                _remove(i);
                continue;
            }
            if (register.acked(id)) {
                // Ack reached the Register but not us: confirmed all the same.
                acked[id] = true;
                closed[id] = true;
                emit Confirmed(id, cmds[id].attempts);
                _remove(i);
                continue;
            }
            Cmd storage c = cmds[id];
            if (block.timestamp < c.deadline) {
                i++;
                continue;
            }
            if (c.attempts >= MAX_ATTEMPTS) {
                closed[id] = true;
                emit Stuck(id);
                _remove(i);
                continue;
            }
            uint256 cost = c.kind == KIND_FUND ? FUND_COST : 1;
            if (cost > budget) break;
            budget -= cost;
            uint8 attempt = c.attempts + 1;
            uint64 gasLimit = _gasFor(c.kind, attempt);
            if (!register.resend(c.kind, c.ref, c.chainId, gasLimit)) {
                closed[id] = true; // already acked or no longer resendable
                _remove(i);
                continue;
            }
            c.attempts = attempt;
            c.deadline = uint64(block.timestamp + ACK_TIMEOUT);
            emit Resend(id, attempt, gasLimit);
            i++;
        }
        cursor = i;
    }

    function _gasFor(uint8 kind, uint8 attempt) internal view returns (uint64 g) {
        uint64 base = register.baseGas(kind);
        g = base * (attempt + 1) / 2; // attempt 1: 1x, 2: 1.5x, 3: 2x
        if (g > MAX_GAS) g = MAX_GAS;
    }

    function _remove(uint256 i) internal {
        pending[i] = pending[pending.length - 1];
        pending.pop();
    }

    function _syncCron() internal {
        bool need = pending.length != 0;
        if (need == cronOn) return;
        cronOn = need;
        if (need) SYSTEM.subscribe(block.chainid, CRON_EMITTER, CRON10, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        else SYSTEM.unsubscribe(block.chainid, CRON_EMITTER, CRON10, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit CronSet(need);
    }

    function _checkFunding() internal {
        uint256 d = SYSTEM.debt(address(register));
        if (d != 0 && outageSince == 0) {
            outageSince = block.timestamp;
            emit FundingAlarm(address(register), d, block.timestamp);
        } else if (d == 0 && outageSince != 0) {
            emit OutageEnded(address(register), outageSince, block.timestamp);
            outageSince = 0;
        }
    }

    function pendingCount() external view returns (uint256) {
        return pending.length;
    }

    function coverDebt() external {
        _coverDebt();
    }
}
