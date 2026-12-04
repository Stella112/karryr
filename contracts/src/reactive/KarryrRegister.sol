// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib/base/AbstractReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// @title KarryrRegister — the official cross-chain record of kAAPL.
/// @notice Phase 1: supply + in-transit mirror, delayed bridge mints.
///         Phase 2: per-holder balances, record-date snapshot, dividend state machine, KARRYR Proof invariants.
///
/// Point-in-time balances use snapshot-on-write: while a dividend is Armed, the first event dated after the record
/// time that touches a holder (or a chain's supply, or total issuance) stores the pre-event value. At the cut the
/// record-time value is the snapshot if taken, else the live value. Every stock event carries its origin timestamp.
///
/// In transit at the record time = burned at or before it and not minted by it. Those units are credited to the
/// transfer's recipient on the destination chain; the source chain no longer holds them (they were burned).
contract KarryrRegister is AbstractReactive {
    // Cron: https://dev.reactive.network/reactive-contracts, verified on Lasna 2026-11-30 (docs/VERIFIED_ADDRESSES.md)
    address internal constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;
    uint256 internal constant CRON100 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    /// @dev Cron100 (~2 min) while waiting; Cron10 once something is due within this window (cut, ex-date, pay,
    ///      split step) or a bridge mint is queued.
    uint256 internal constant FAST_WINDOW = 240;

    uint256 internal constant T_ISSUED = uint256(keccak256("Issued(address,uint256,uint256)"));
    uint256 internal constant T_RAW = uint256(keccak256("RawTransfer(address,address,uint256,uint256)"));
    uint256 internal constant T_BURN =
        uint256(keccak256("BridgeBurn(bytes32,address,address,uint256,uint256,uint256,uint256)"));
    uint256 internal constant T_MINT = uint256(keccak256("BridgeMint(bytes32,address,uint256,uint256)"));
    uint256 internal constant T_ACK = uint256(keccak256("Ack(bytes32,uint256)"));
    uint256 internal constant T_DIV = uint256(keccak256("DividendDeclared(uint256,uint256,uint256,uint256)"));
    uint256 internal constant T_SPLIT = uint256(keccak256("SplitDeclared(uint256,uint256,uint256,uint256)"));
    uint256 internal constant T_SPLIT_ABORT = uint256(keccak256("SplitAborted(uint256)"));
    // Cumulative per chain, so a missed event is healed by the next one or by Payout.syncPaid (re-emits it).
    uint256 internal constant T_SETTLE = uint256(keccak256("SettlementBalance(uint256,uint256,uint256,uint256)"));
    uint256 internal constant T_DEPOSITED = uint256(keccak256("Deposited(address,uint256,uint256)"));
    uint256 internal constant T_WITHDRAWN = uint256(keccak256("Withdrawn(address,uint256,uint256)"));
    uint256 internal constant T_CUSTODY = uint256(keccak256("Custody(address,uint256,uint8,uint256)"));
    uint256 internal constant T_HSYNC = uint256(keccak256("HolderSync(address,uint256,uint256)"));
    uint256 internal constant T_SSYNC = uint256(keccak256("SupplySync(uint256,uint256)"));

    /// @dev Live finding 2026-11-30: with a 300k limit the Unichain proxy forwarded ~119k to Control and the mint ran
    ///      out of gas (tx 0xbc14649f...f8e2). The proxy keeps ~181k of the limit for itself; mint path needs ~130k.
    uint64 internal constant MINT_GAS = 600_000;
    uint64 public constant FUND_GAS = 2_000_000;
    /// @dev Pay-time command: pays up to MAX_ENTRIES_PER_CHAIN beneficiaries, each possibly running a mandate
    ///      (router swap + Aave repay). Sized generously; the destination Control pays for it.
    uint64 public constant PAY_GAS = 9_000_000;
    /// @dev Split commands touch the stock and every split target (orders/alerts loops bounded at 50 each).
    uint64 internal constant SPLIT_GAS = 1_500_000;
    uint64 internal constant EXDIV_GAS = 400_000;
    /// @dev Prepare (pause) is sent this long before the split's effective time; commit at the effective time.
    uint256 internal constant PREPARE_LEAD = 30;

    // Split states (KARRYR Sync)
    uint8 public constant S_DECLARED = 1;
    uint8 public constant S_PREPARING = 2; // pause sent, waiting for both Acks
    uint8 public constant S_PREPARED = 3; // both paused, waiting for the effective time
    uint8 public constant S_COMMITTING = 4; // multiplier + rescale sent, waiting for both Acks (forward-only)
    uint8 public constant S_RESUMING = 5; // resume sent only after every chain acked the commit
    uint8 public constant S_DONE = 6;
    uint8 public constant S_ABORTING = 7;
    uint8 public constant S_ABORTED = 8;
    uint8 public constant S_REJECTED = 9;
    uint8 internal constant STEP_PREPARE = 1;
    uint8 internal constant STEP_COMMIT = 2;
    uint8 internal constant STEP_RESUME = 3;
    uint256 public constant MAX_PER_TICK = 6;
    uint256 internal constant SAFETY_MARGIN = 60;
    uint256 internal constant MAX_HOLDERS_PER_CHAIN = 16;
    /// @dev Entries per chain incl. custodian depositors. Gas-tested: a full cut stays under the 700k react budget.
    uint256 internal constant MAX_ENTRIES_PER_CHAIN = 20;

    // Dividend states
    uint8 public constant NONE = 0;
    uint8 public constant ARMED = 1; // cron subscribed, snapshot-on-write active
    uint8 public constant FUNDING = 2; // cut done, fund commands sent, waiting for both Acks
    uint8 public constant OPEN = 3;
    uint8 internal constant PAYING = 4;
    uint8 public constant CLOSED = 5;
    uint8 public constant FAILED = 6;

    struct ChainCfg {
        address stock;
        address bridge;
        address control;
        address payout;
        address lending; // custodian: its kAAPL is attributed to depositors (KARRYR Rights)
    }

    struct Xfer {
        uint256 srcChainId;
        uint256 dstChainId;
        address from;
        address recipient;
        uint256 amountRaw;
        uint256 burnTime;
        uint256 mintTime;
        bool burnSeen;
        bool mintSeen;
        bool requested;
    }

    struct Div {
        uint8 state;
        uint8 acks;
        uint256 amountPerShare;
        uint256 recordTime;
        uint256 payTime;
        int256 total;
        int256 allocated;
        int256 withheld;
        int256 residual;
        uint256 paid;
    }

    uint256 public immutable chainA; // Base Sepolia (issuer chain)
    uint256 public immutable chainB; // Unichain Sepolia
    address public immutable issuer;
    uint256 public immutable delay;
    mapping(uint256 => ChainCfg) public cfg;

    // ---- supply mirror
    mapping(uint256 => int256) public supply;
    int256 public inTransit;
    int256 public totalIssued;

    // ---- holder mirror
    mapping(uint256 => mapping(address => int256)) internal bal;
    mapping(uint256 => address[]) internal _holders;
    mapping(uint256 => mapping(address => bool)) internal isHolder;

    // ---- bridge
    mapping(bytes32 => Xfer) public xfers;
    bytes32[] public queue;
    uint256 internal cursor;
    bytes32[] internal _unminted;
    mapping(bytes32 => uint256) internal _unmintedIdx; // 1-based
    uint8 public cronMode; // 0 off, 1 slow (Cron100), 2 fast (Cron10)
    mapping(uint256 => uint64) internal cmdSeq; // per destination chain
    // Recovery: after a sync, delta events dated at or before it are already included in the synced value.
    mapping(uint256 => uint256) internal supplySyncedAt;
    mapping(uint256 => mapping(uint256 => uint256)) internal paidOn; // action => chain => cumulative paid
    mapping(uint256 => mapping(address => uint256)) internal holderSyncedAt;

    // ---- dividends
    mapping(uint256 => Div) public divs;
    uint256 public armedId; // at most one dividend is Armed at a time
    mapping(uint256 => mapping(uint256 => mapping(address => bool))) internal snapTaken;
    mapping(uint256 => mapping(uint256 => mapping(address => int256))) internal snapBal;
    mapping(uint256 => mapping(uint256 => bool)) internal supplySnapTaken;
    mapping(uint256 => mapping(uint256 => int256)) internal supplySnap;
    mapping(uint256 => bool) internal totalSnapTaken;
    mapping(uint256 => int256) internal totalSnap;
    mapping(uint256 => bytes32[]) internal _credits; // transfers burned <= rt, minted > rt
    mapping(bytes32 => uint256) internal cmdAction;
    address public immutable owner;
    address public watchdog;
    uint8 internal constant KIND_MINT = 1;
    uint8 internal constant KIND_FUND = 2;
    uint8 internal constant KIND_PAY = 3;
    uint8 internal constant KIND_SPLIT = 4;
    uint8 internal constant KIND_EXDIV = 5;

    struct Split {
        uint8 state;
        uint8 acks;
        uint64 num;
        uint64 den;
        uint64 effectiveTime;
    }

    mapping(uint256 => Split) public splits;
    uint256 public activeSplit;
    /// @dev Cumulative multiplier (1e18 = 1) as committed on every chain. Dividends are declared per display share
    ///      and converted to per raw unit with it.
    uint256 public multiplier = 1e18;
    mapping(uint256 => bool) public exDivSent;
    uint256[] internal payPending; // OPEN dividends waiting for payTime; paid by a Register command, no keeper

    // ---- custody (KARRYR Rights)
    mapping(uint256 => mapping(address => bool)) public isCustodian;
    mapping(uint256 => mapping(address => mapping(address => int256))) public custody; // chain => custodian => user
    mapping(uint256 => mapping(address => address[])) internal _depositors;
    mapping(uint256 => mapping(address => mapping(address => bool))) internal _isDepositor;
    mapping(uint256 => mapping(uint256 => mapping(address => mapping(address => bool)))) internal _custSnapTaken;
    mapping(uint256 => mapping(uint256 => mapping(address => mapping(address => int256)))) internal _custSnap;

    // ---- commands / dedupe
    mapping(bytes32 => bool) internal seenLog;
    mapping(bytes32 => bool) public acked;

    event Invariant(
        uint256 indexed actionId, int256 supplyBase, int256 supplyUni, int256 inTransit, int256 total, bool holds
    );
    event DividendBalance(uint256 indexed actionId, int256 total, int256 allocated, int256 withheld, int256 residual);
    event DividendState(uint256 indexed actionId, uint8 state);
    event DividendRejected(uint256 indexed actionId, uint256 reason);
    event ChainSnapshot(uint256 indexed actionId, uint256 indexed chainId, uint256 supplyRaw, uint256 entries, uint256 amount);
    event LateEvent(uint256 indexed actionId, uint256 indexed chainId, uint256 eventTime);
    event TransferQueued(bytes32 indexed transferId, uint256 dueTime);
    event MintRequested(bytes32 indexed transferId, bytes32 indexed commandId, uint256 dstChainId);
    event FundRequested(uint256 indexed actionId, bytes32 indexed commandId, uint256 chainId);
    event PayRequested(uint256 indexed actionId, bytes32 indexed commandId, uint256 chainId);
    event CommandAcked(bytes32 indexed commandId, uint256 indexed chainId);
    event CronSet(bool on);
    event CronMode(uint8 mode);
    /// @notice Every outgoing command: epoch = the action it belongs to (0 for bridge mints), seq = per-chain counter.
    ///         Re-sends get a new seq but keep the commandId, so a duplicate does nothing at the destination.
    event CommandIssued(bytes32 indexed commandId, uint256 indexed chainId, uint64 epoch, uint64 seq);
    event Resent(bytes32 indexed commandId, uint8 kind, uint256 chainId, uint64 gasLimit);
    event SplitState(uint256 indexed actionId, uint8 state);
    /// @dev ref = actionId << 8 | step (the Watchdog passes it back to resend)
    event SplitRequested(uint256 indexed ref, bytes32 indexed commandId, uint256 chainId);
    event SplitAbortRefused(uint256 indexed actionId, uint8 state);
    event MultiplierCommitted(uint256 indexed actionId, uint256 multiplier);
    event ExDividendRequested(uint256 indexed actionId, bytes32 indexed commandId, uint256 chainId);

    error UnknownLog();
    error NotWatchdog();
    error NotOwner();
    error AlreadySet();

    constructor(uint256 chainA_, ChainCfg memory a, uint256 chainB_, ChainCfg memory b, address issuer_, uint256 delay_)
        payable
    {
        owner = msg.sender;
        chainA = chainA_;
        chainB = chainB_;
        issuer = issuer_;
        delay = delay_;
        cfg[chainA_] = a;
        cfg[chainB_] = b;
        isCustodian[chainA_][a.lending] = true;
        isCustodian[chainB_][b.lending] = true;
        _subscribeChain(chainA_, a);
        _subscribeChain(chainB_, b);
        SYSTEM.subscribe(chainA_, issuer_, T_DIV, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainA_, issuer_, T_SPLIT, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainA_, issuer_, T_SPLIT_ABORT, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function _subscribeChain(uint256 chainId, ChainCfg memory c) internal {
        SYSTEM.subscribe(chainId, c.stock, T_ISSUED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.stock, T_RAW, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.bridge, T_BURN, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.bridge, T_MINT, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.control, T_ACK, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.payout, T_SETTLE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.lending, T_DEPOSITED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.lending, T_WITHDRAWN, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.stock, T_HSYNC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainId, c.stock, T_SSYNC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    // ================================================================== react

    function react(LogRecord calldata log) external onlySystem {
        if (log.contractAddress == CRON_EMITTER && (log.topic0 == CRON10 || log.topic0 == CRON100)) {
            _onCron();
            return;
        }
        if (log.chainId == chainA && log.contractAddress == issuer) {
            if (log.topic0 == T_DIV) _onDeclared(log);
            else if (log.topic0 == T_SPLIT) _onSplitDeclared(log);
            else if (log.topic0 == T_SPLIT_ABORT) _onSplitAborted(log.topic1);
            else revert UnknownLog();
            return;
        }
        ChainCfg memory c = cfg[log.chainId];
        if (c.stock == address(0)) revert UnknownLog();

        if (log.contractAddress == c.stock && log.topic0 == T_RAW) _onRaw(log);
        else if (log.contractAddress == c.stock && log.topic0 == T_ISSUED) _onIssued(log);
        else if (log.contractAddress == c.stock && log.topic0 == T_HSYNC) _onHolderSync(log);
        else if (log.contractAddress == c.stock && log.topic0 == T_SSYNC) _onSupplySync(log);
        else if (log.contractAddress == c.bridge && log.topic0 == T_BURN) _onBurn(log);
        else if (log.contractAddress == c.bridge && log.topic0 == T_MINT) _onMint(log);
        else if (log.contractAddress == c.control && log.topic0 == T_ACK) _onAck(log);
        else if (log.contractAddress == c.payout && log.topic0 == T_SETTLE) _onPaid(log);
        else if (log.contractAddress == c.lending && log.topic0 == T_DEPOSITED) _onCustody(log, 0);
        else if (log.contractAddress == c.lending && log.topic0 == T_WITHDRAWN) _onCustody(log, 1);
        else if (log.topic0 == T_CUSTODY && isCustodian[log.chainId][log.contractAddress]) _onCustody(log, 2);
        else revert UnknownLog();
    }

    // ---------------------------------------------------------------- stock / bridge

    function _firstSeen(LogRecord calldata log) internal returns (bool) {
        bytes32 key = keccak256(abi.encode(log.chainId, log.txHash, log.logIndex));
        if (seenLog[key]) return false;
        seenLog[key] = true;
        return true;
    }

    function _onRaw(LogRecord calldata log) internal {
        if (!_firstSeen(log)) return;
        address from = address(uint160(log.topic1));
        address to = address(uint160(log.topic2));
        (uint256 amountRaw, uint256 time) = abi.decode(log.data, (uint256, uint256));
        uint256 c = log.chainId;
        if (from != address(0) && time > holderSyncedAt[c][from]) {
            _touchHolder(c, from, time);
            bal[c][from] -= _i(amountRaw);
        }
        if (to != address(0)) {
            _addHolder(c, to);
            if (time > holderSyncedAt[c][to]) {
                _touchHolder(c, to, time);
                bal[c][to] += _i(amountRaw);
            }
        }
    }

    function _onIssued(LogRecord calldata log) internal {
        if (!_firstSeen(log)) return;
        (uint256 amountRaw, uint256 time) = abi.decode(log.data, (uint256, uint256));
        _touchTotal(time);
        if (time > supplySyncedAt[log.chainId]) {
            _touchSupply(log.chainId, time);
            supply[log.chainId] += _i(amountRaw);
        }
        totalIssued += _i(amountRaw);
        _emitInvariant();
    }

    /// @param mode 0 = Deposited (delta +), 1 = Withdrawn (delta -), 2 = Custody (absolute amount, Rights adapters)
    function _onCustody(LogRecord calldata log, uint8 mode) internal {
        if (!_firstSeen(log)) return;
        uint256 c = log.chainId;
        address cust = log.contractAddress;
        address user = address(uint160(log.topic1));
        uint256 amountRaw;
        uint256 time;
        if (mode == 2) (amountRaw,, time) = abi.decode(log.data, (uint256, uint8, uint256));
        else (amountRaw, time) = abi.decode(log.data, (uint256, uint256));
        uint256 aid = armedId;
        if (aid == 0) {
            _checkLate(c, time);
        } else if (time > divs[aid].recordTime && !_custSnapTaken[aid][c][cust][user]) {
            _custSnapTaken[aid][c][cust][user] = true;
            _custSnap[aid][c][cust][user] = custody[c][cust][user];
        }
        if (!_isDepositor[c][cust][user]) {
            _isDepositor[c][cust][user] = true;
            _depositors[c][cust].push(user);
        }
        if (mode == 2) custody[c][cust][user] = _i(amountRaw);
        else custody[c][cust][user] += mode == 0 ? _i(amountRaw) : -_i(amountRaw);
    }

    function custodyAt(uint256 aid, uint256 c, address cust, address user) internal view returns (int256) {
        return _custSnapTaken[aid][c][cust][user] ? _custSnap[aid][c][cust][user] : custody[c][cust][user];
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
        x.from = address(uint160(log.topic2));
        x.recipient = address(uint160(log.topic3));
        x.amountRaw = amountRaw;
        x.burnTime = burnTime;
        if (burnTime > supplySyncedAt[src]) {
            _touchSupply(src, burnTime);
            supply[src] -= _i(amountRaw);
        }
        inTransit += _i(amountRaw);
        if (!x.mintSeen) {
            _unminted.push(id);
            _unmintedIdx[id] = _unminted.length;
            queue.push(id);
            emit TransferQueued(id, burnTime + delay);
            _syncCron();
        }
        _emitInvariant();
    }

    function _onMint(LogRecord calldata log) internal {
        bytes32 id = bytes32(log.topic1);
        Xfer storage x = xfers[id];
        if (x.mintSeen) return;
        (uint256 amountRaw, uint256 mintTime) = abi.decode(log.data, (uint256, uint256));
        x.mintSeen = true;
        x.mintTime = mintTime;
        if (mintTime > supplySyncedAt[log.chainId]) {
            _touchSupply(log.chainId, mintTime);
            supply[log.chainId] += _i(amountRaw);
        }
        inTransit -= _i(amountRaw);
        _removeUnminted(id);
        uint256 aid = armedId;
        if (aid != 0 && x.burnSeen) {
            uint256 rt = divs[aid].recordTime;
            if (x.burnTime <= rt && mintTime > rt) _credits[aid].push(id);
        }
        _emitInvariant();
    }

    function _addHolder(uint256 c, address h) internal {
        if (!isHolder[c][h]) {
            isHolder[c][h] = true;
            _holders[c].push(h);
        }
    }

    /// @dev Recovery: adopt the chain's actual balance / supply (absolute). Later-dated deltas still apply; earlier ones
    ///      are skipped because the synced value already includes them.
    function _onHolderSync(LogRecord calldata log) internal {
        if (!_firstSeen(log)) return;
        address h = address(uint160(log.topic1));
        (uint256 raw, uint256 time) = abi.decode(log.data, (uint256, uint256));
        uint256 c = log.chainId;
        if (time <= holderSyncedAt[c][h]) return;
        _addHolder(c, h);
        _touchHolder(c, h, time);
        holderSyncedAt[c][h] = time;
        bal[c][h] = _i(raw);
    }

    function _onSupplySync(LogRecord calldata log) internal {
        if (!_firstSeen(log)) return;
        (uint256 raw, uint256 time) = abi.decode(log.data, (uint256, uint256));
        uint256 c = log.chainId;
        if (time <= supplySyncedAt[c]) return;
        _touchSupply(c, time);
        supplySyncedAt[c] = time;
        supply[c] = _i(raw);
        _emitInvariant();
    }

    function _removeUnminted(bytes32 id) internal {
        uint256 idx = _unmintedIdx[id];
        if (idx == 0) return;
        bytes32 last = _unminted[_unminted.length - 1];
        _unminted[idx - 1] = last;
        _unmintedIdx[last] = idx;
        _unminted.pop();
        delete _unmintedIdx[id];
    }

    // ---------------------------------------------------------------- snapshot-on-write

    function _touchHolder(uint256 c, address h, uint256 t) internal {
        uint256 aid = armedId;
        if (aid == 0) return _checkLate(c, t);
        if (t <= divs[aid].recordTime || snapTaken[aid][c][h]) return;
        snapTaken[aid][c][h] = true;
        snapBal[aid][c][h] = bal[c][h];
    }

    function _touchSupply(uint256 c, uint256 t) internal {
        uint256 aid = armedId;
        if (aid == 0) return _checkLate(c, t);
        if (t <= divs[aid].recordTime || supplySnapTaken[aid][c]) return;
        supplySnapTaken[aid][c] = true;
        supplySnap[aid][c] = supply[c];
    }

    function _touchTotal(uint256 t) internal {
        uint256 aid = armedId;
        if (aid == 0 || t <= divs[aid].recordTime || totalSnapTaken[aid]) return;
        totalSnapTaken[aid] = true;
        totalSnap[aid] = totalIssued;
    }

    /// @dev An event dated at/before the latest cut's record time that arrives after the cut was missed by it.
    uint256 internal lastCutId;

    function _checkLate(uint256 c, uint256 t) internal {
        uint256 id = lastCutId;
        if (id != 0 && t <= divs[id].recordTime) emit LateEvent(id, c, t);
    }

    function holderAt(uint256 aid, uint256 c, address h) public view returns (int256) {
        return snapTaken[aid][c][h] ? snapBal[aid][c][h] : bal[c][h];
    }

    function supplyAt(uint256 aid, uint256 c) internal view returns (int256) {
        return supplySnapTaken[aid][c] ? supplySnap[aid][c] : supply[c];
    }

    function totalAt(uint256 aid) internal view returns (int256) {
        return totalSnapTaken[aid] ? totalSnap[aid] : totalIssued;
    }

    // ---------------------------------------------------------------- dividends

    function _onDeclared(LogRecord calldata log) internal {
        uint256 id = log.topic1;
        if (divs[id].state != NONE) return;
        (uint256 aps, uint256 rt, uint256 pt) = abi.decode(log.data, (uint256, uint256, uint256));
        if (armedId != 0) {
            emit DividendRejected(id, 1); // another dividend is still before its cut
            return;
        }
        if (block.timestamp > rt) {
            emit DividendRejected(id, 2); // record time already passed on Lasna: snapshot would be incomplete
            return;
        }
        if (activeSplit != 0) {
            emit DividendRejected(id, 3); // a split is in progress: per-share amount would be ambiguous
            return;
        }
        Div storage d = divs[id];
        d.amountPerShare = aps * multiplier / 1e18; // per 1e18 raw units
        d.recordTime = rt;
        d.payTime = pt;
        d.state = ARMED;
        armedId = id;
        emit DividendState(id, ARMED);
        _syncCron();
    }

    struct Cut {
        int256 sA;
        int256 sB;
        int256 inT;
        int256 total;
        int256 sumA;
        int256 sumB;
        bool ok;
    }

    function _cut(uint256 id) internal {
        Div storage d = divs[id];
        armedId = 0;
        lastCutId = id;
        Cut memory k;
        k.sA = supplyAt(id, chainA);
        k.sB = supplyAt(id, chainB);
        k.total = totalAt(id);
        k.ok = _holders[chainA].length <= MAX_HOLDERS_PER_CHAIN && _holders[chainB].length <= MAX_HOLDERS_PER_CHAIN;
        if (k.ok) {
            (k.sumA, k.ok) = _sumHolders(id, chainA);
            bool okB;
            (k.sumB, okB) = _sumHolders(id, chainB);
            k.ok = k.ok && okB;
        }
        bytes32[] memory credits = _creditList(id, d.recordTime);
        for (uint256 i; i < credits.length; i++) {
            k.inT += _i(xfers[credits[i]].amountRaw);
        }
        k.ok = k.ok && k.sA >= 0 && k.sB >= 0 && k.sumA == k.sA && k.sumB == k.sB && k.sA + k.sB + k.inT == k.total;
        emit Invariant(id, k.sA, k.sB, k.inT, k.total, k.ok);
        if (!k.ok) return _fail(id);

        Fund memory fA = _fundData(id, chainA, credits);
        Fund memory fB = _fundData(id, chainB, credits);
        if (!fA.ok || !fB.ok) {
            emit Invariant(id, k.sA, k.sB, k.inT, k.total, false); // custody attribution exceeds custodian balance
            return _fail(id);
        }
        _balanceAndFund(id, k.total, fA, fB);
    }

    function _balanceAndFund(uint256 id, int256 totalRaw, Fund memory fA, Fund memory fB) internal {
        Div storage d = divs[id];
        int256 allocated = _i(fA.amount + fB.amount);
        int256 withheld = _i((fA.withheldRaw + fB.withheldRaw) * d.amountPerShare / 1e18);
        int256 total = _i(uint256(totalRaw) * d.amountPerShare / 1e18);
        int256 residual = total - allocated - withheld;
        d.total = total;
        d.allocated = allocated;
        d.withheld = withheld;
        d.residual = residual;
        emit DividendBalance(id, total, allocated, withheld, residual);
        // Rounding is per entry (floor) plus one per withheld sum: residual must be in [0, entries + 2].
        uint256 entries = fA.ben.length + fA.creditTo.length + fB.ben.length + fB.creditTo.length;
        if (residual < 0 || residual > _i(entries + 2)) return _fail(id);

        emit ChainSnapshot(id, chainA, fA.supplyRaw, fA.ben.length + fA.creditTo.length, fA.amount);
        emit ChainSnapshot(id, chainB, fB.supplyRaw, fB.ben.length + fB.creditTo.length, fB.amount);
        _requestFund(id, chainA, fA);
        _requestFund(id, chainB, fB);
        d.state = FUNDING;
        emit DividendState(id, FUNDING);
    }

    function _fail(uint256 id) internal {
        divs[id].state = FAILED;
        emit DividendState(id, FAILED);
    }

    function _sumHolders(uint256 id, uint256 c) internal view returns (int256 s, bool ok) {
        ok = true;
        address[] storage hs = _holders[c];
        for (uint256 i; i < hs.length; i++) {
            int256 v = holderAt(id, c, hs[i]);
            if (v < 0) ok = false;
            s += v;
        }
    }

    /// Transfers in flight at the record time: burned <= rt and (not minted, or minted > rt).
    function _creditList(uint256 id, uint256 rt) internal view returns (bytes32[] memory out) {
        bytes32[] storage post = _credits[id];
        uint256 n = post.length;
        for (uint256 i; i < _unminted.length; i++) {
            if (xfers[_unminted[i]].burnTime <= rt) n++;
        }
        out = new bytes32[](n);
        uint256 k;
        for (uint256 i; i < post.length; i++) {
            out[k++] = post[i];
        }
        for (uint256 i; i < _unminted.length; i++) {
            if (xfers[_unminted[i]].burnTime <= rt) out[k++] = _unminted[i];
        }
    }

    /// Mirrors KarryrPayout.FundData. Entries are (holder, beneficiary, raw): a direct holder has
    /// beneficiary == holder; a custodian (lending) is expanded into one entry per depositor, grouped together,
    /// with beneficiary = depositor. A custodian with no attributed depositor still gets one (custodian, 0, 0)
    /// marker entry so its balance is accounted for as withheld.
    struct Fund {
        address[] holder;
        address[] ben;
        uint256[] raw;
        uint256 withheldRaw;
        bytes32[] creditIds;
        address[] creditTo;
        uint256[] creditRaw;
        uint256 amount;
        uint256 supplyRaw;
        bool ok;
    }

    function _countEntries(uint256 id, uint256 c) internal view returns (uint256 n) {
        address[] storage hs = _holders[c];
        for (uint256 i; i < hs.length; i++) {
            if (holderAt(id, c, hs[i]) <= 0) continue;
            if (!isCustodian[c][hs[i]]) {
                n++;
                continue;
            }
            address[] storage ds = _depositors[c][hs[i]];
            uint256 k;
            for (uint256 j; j < ds.length; j++) {
                if (custodyAt(id, c, hs[i], ds[j]) > 0) k++;
            }
            n += k == 0 ? 1 : k;
        }
    }

    function _fundData(uint256 id, uint256 c, bytes32[] memory credits) internal view returns (Fund memory f) {
        uint256 aps = divs[id].amountPerShare;
        uint256 n = _countEntries(id, c);
        if (n > MAX_ENTRIES_PER_CHAIN) return f; // f.ok == false
        f.holder = new address[](n);
        f.ben = new address[](n);
        f.raw = new uint256[](n);
        f.ok = true;
        uint256 k;
        address[] storage hs = _holders[c];
        for (uint256 i; i < hs.length; i++) {
            address h = hs[i];
            int256 v = holderAt(id, c, h);
            if (v <= 0) continue;
            f.supplyRaw += uint256(v);
            if (!isCustodian[c][h]) {
                f.holder[k] = h;
                f.ben[k] = h;
                f.raw[k++] = uint256(v);
                f.amount += uint256(v) * aps / 1e18;
                continue;
            }
            uint256 start = k;
            int256 attributed;
            address[] storage ds = _depositors[c][h];
            for (uint256 j; j < ds.length; j++) {
                int256 cv = custodyAt(id, c, h, ds[j]);
                if (cv < 0) f.ok = false;
                if (cv <= 0) continue;
                attributed += cv;
                f.holder[k] = h;
                f.ben[k] = ds[j];
                f.raw[k++] = uint256(cv);
                f.amount += uint256(cv) * aps / 1e18;
            }
            if (k == start) {
                f.holder[k] = h;
                f.ben[k] = address(0);
                f.raw[k++] = 0;
            }
            if (attributed > v) f.ok = false;
            else f.withheldRaw += uint256(v - attributed);
        }
        n = 0;
        for (uint256 i; i < credits.length; i++) {
            if (xfers[credits[i]].dstChainId == c) n++;
        }
        f.creditIds = new bytes32[](n);
        f.creditTo = new address[](n);
        f.creditRaw = new uint256[](n);
        k = 0;
        for (uint256 i; i < credits.length; i++) {
            Xfer storage x = xfers[credits[i]];
            if (x.dstChainId != c) continue;
            f.creditIds[k] = credits[i];
            f.creditTo[k] = x.recipient;
            f.creditRaw[k++] = x.amountRaw;
            f.amount += x.amountRaw * aps / 1e18;
            f.supplyRaw += x.amountRaw;
        }
    }

    function _requestFund(uint256 id, uint256 c, Fund memory f) internal {
        _sendFund(id, c, f, FUND_GAS);
        emit FundRequested(id, fundCommandId(id, c), c);
    }

    function _sendFund(uint256 id, uint256 c, Fund memory f, uint64 gasLimit) internal {
        _issued(fundCommandId(id, c), c, id);
        bytes32 cmd = fundCommandId(id, c);
        cmdAction[cmd] = id;
        Div storage d = divs[id];
        // Encoding matches KarryrPayout.FundData field order.
        bytes memory fundData = abi.encode(
            id,
            uint64(id),
            d.recordTime,
            d.payTime,
            d.amountPerShare,
            f.holder,
            f.ben,
            f.raw,
            f.withheldRaw,
            f.creditIds,
            f.creditTo,
            f.creditRaw
        );
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: c,
                recipient: cfg[c].control,
                gasLimit: gasLimit,
                payload: abi.encodeWithSignature("dividendFund(address,bytes32,bytes)", address(0), cmd, fundData)
            })
        );
    }

    function _onAck(LogRecord calldata log) internal {
        bytes32 commandId = bytes32(log.topic1);
        if (acked[commandId]) return;
        acked[commandId] = true;
        emit CommandAcked(commandId, log.topic2);
        if (activeSplit != 0) _onSplitAck(commandId);
        uint256 id = cmdAction[commandId];
        if (id == 0) return;
        Div storage d = divs[id];
        if (d.state != FUNDING) return;
        if (++d.acks == 2) {
            d.state = OPEN;
            emit DividendState(id, OPEN);
            if (d.allocated == 0) {
                d.state = CLOSED;
                emit DividendState(id, CLOSED);
            } else {
                payPending.push(id);
                _syncCron();
            }
        }
    }

    function _onPaid(LogRecord calldata log) internal {
        uint256 id = log.topic1;
        (, uint256 cum,) = abi.decode(log.data, (uint256, uint256, uint256));
        uint256 prev = paidOn[id][log.chainId];
        if (cum <= prev) return;
        paidOn[id][log.chainId] = cum;
        Div storage d = divs[id];
        d.paid += cum - prev;
        if (d.state == OPEN) {
            d.state = PAYING;
            emit DividendState(id, PAYING);
        }
        if (_i(d.paid) == d.allocated && (d.state == PAYING)) {
            d.state = CLOSED;
            emit DividendState(id, CLOSED);
        }
    }

    // ---------------------------------------------------------------- cron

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
            _sendMint(id, MINT_GAS);
            emit MintRequested(id, mintCommandId(id), x.dstChainId);
            sent++;
            i++;
        }
        cursor = i;

        // The cut has priority; the ex-dividend command (demo pool price drops by the dividend) goes out on a tick
        // between the record time and the cut, or on the first tick after the cut. Never for a failed dividend.
        uint256 aid = armedId;
        if (aid != 0 && block.timestamp >= divs[aid].recordTime + SAFETY_MARGIN) {
            _cut(aid);
        } else if (aid != 0 && block.timestamp >= divs[aid].recordTime && !exDivSent[aid]) {
            _exDiv(aid);
        } else if (aid == 0 && lastCutId != 0 && !exDivSent[lastCutId] && divs[lastCutId].state != FAILED) {
            _exDiv(lastCutId);
        }

        uint256 sid = activeSplit;
        if (sid != 0) {
            Split storage sp = splits[sid];
            if (sp.state == S_DECLARED && block.timestamp + PREPARE_LEAD >= sp.effectiveTime) {
                _splitStep(sid, S_PREPARING, STEP_PREPARE);
            } else if (sp.state == S_PREPARED && block.timestamp >= sp.effectiveTime) {
                _splitStep(sid, S_COMMITTING, STEP_COMMIT);
            }
        }

        uint256 k;
        while (k < payPending.length) {
            uint256 pid = payPending[k];
            if (block.timestamp < divs[pid].payTime + SAFETY_MARGIN) {
                k++;
                continue;
            }
            _requestPay(pid, chainA);
            _requestPay(pid, chainB);
            payPending[k] = payPending[payPending.length - 1];
            payPending.pop();
        }
        _syncCron();
    }

    function cronOn() public view returns (bool) {
        return cronMode != 0;
    }

    function _syncCron() internal {
        uint8 mode;
        if (cursor < queue.length || activeSplit != 0) {
            mode = 2;
        } else {
            uint256 soon = block.timestamp + FAST_WINDOW;
            uint256 aid = armedId;
            if (aid != 0) mode = soon >= divs[aid].recordTime ? 2 : 1;
            for (uint256 k; k < payPending.length && mode < 2; k++) {
                mode = soon >= divs[payPending[k]].payTime + SAFETY_MARGIN ? 2 : 1;
            }
            if (mode < 2 && aid == 0 && lastCutId != 0 && !exDivSent[lastCutId] && divs[lastCutId].state != FAILED) mode = 2;
        }
        uint8 cur = cronMode;
        if (mode == cur) return;
        if (cur != 0) {
            SYSTEM.unsubscribe(block.chainid, CRON_EMITTER, cur == 2 ? CRON10 : CRON100, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
        if (mode != 0) {
            SYSTEM.subscribe(block.chainid, CRON_EMITTER, mode == 2 ? CRON10 : CRON100, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        }
        cronMode = mode;
        if ((cur == 0) != (mode == 0)) emit CronSet(mode != 0);
        emit CronMode(mode);
    }

    // ---------------------------------------------------------------- views / helpers

    function mintCommandId(bytes32 transferId) public pure returns (bytes32) {
        return keccak256(abi.encode("MINT", transferId));
    }

    function _requestPay(uint256 id, uint256 c) internal {
        _sendPay(id, c, PAY_GAS);
        emit PayRequested(id, payCommandId(id, c), c);
    }

    function _sendPay(uint256 id, uint256 c, uint64 gasLimit) internal {
        _issued(payCommandId(id, c), c, id);
        bytes32 cmd = payCommandId(id, c);
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: c,
                recipient: cfg[c].control,
                gasLimit: gasLimit,
                payload: abi.encodeWithSignature("dividendPay(address,bytes32,uint256)", address(0), cmd, id)
            })
        );
    }

    function _sendMint(bytes32 id, uint64 gasLimit) internal {
        Xfer storage x = xfers[id];
        _issued(mintCommandId(id), x.dstChainId, 0);
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: x.dstChainId,
                recipient: cfg[x.dstChainId].control,
                gasLimit: gasLimit,
                payload: abi.encodeWithSignature(
                    "bridgeMint(address,bytes32,bytes32,address,uint256)",
                    address(0),
                    mintCommandId(id),
                    id,
                    x.recipient,
                    x.amountRaw
                )
            })
        );
    }

    // ---------------------------------------------------------------- watchdog resend (Phase 5)

    /// @notice Re-request an unacknowledged command with a stepped gas limit. Only KarryrWatchdog.
    ///         The payload is rebuilt from this contract's own state, so the callback still comes from the Register
    ///         (the destinations only accept the Register as callback sender). The commandId is unchanged, so a
    ///         command that did execute is not re-executed (Control dedupe) and is acked again.
    /// @param kind 1 = mint (ref = transferId), 2 = fund (ref = actionId), 3 = pay (ref = actionId)
    /// @return sent false when the command is already acked or not resendable (nothing requested)
    function resend(uint8 kind, bytes32 ref, uint256 c, uint64 gasLimit) external returns (bool sent) {
        if (msg.sender != watchdog) revert NotWatchdog();
        bytes32 cmd;
        if (kind == KIND_MINT) {
            Xfer storage x = xfers[ref];
            if (!x.requested || x.mintSeen) return false;
            cmd = mintCommandId(ref);
            if (acked[cmd]) return false;
            _sendMint(ref, gasLimit);
        } else if (kind == KIND_FUND) {
            uint256 id = uint256(ref);
            cmd = fundCommandId(id, c);
            if (acked[cmd] || divs[id].state != FUNDING || cmdAction[cmd] != id) return false;
            bytes32[] memory credits = _creditList(id, divs[id].recordTime);
            _sendFund(id, c, _fundData(id, c, credits), gasLimit);
        } else if (kind == KIND_PAY) {
            uint256 id = uint256(ref);
            cmd = payCommandId(id, c);
            uint8 st = divs[id].state;
            if (acked[cmd] || (st != OPEN && st != PAYING)) return false;
            _sendPay(id, c, gasLimit);
        } else if (kind == KIND_SPLIT) {
            uint256 id = uint256(ref) >> 8;
            uint8 step = uint8(uint256(ref));
            cmd = splitCommandId(id, step, c);
            if (acked[cmd] || id != activeSplit || step != _stepOf(splits[id].state)) return false;
            _sendSplit(id, step, c, gasLimit);
        } else if (kind == KIND_EXDIV) {
            uint256 id = uint256(ref);
            cmd = exDivCommandId(id, c);
            if (acked[cmd] || !exDivSent[id]) return false;
            _sendExDiv(id, c, gasLimit);
        } else {
            return false;
        }
        emit Resent(cmd, kind, c, gasLimit);
        return true;
    }

    function baseGas(uint8 kind) external pure returns (uint64) {
        if (kind == KIND_MINT) return MINT_GAS;
        if (kind == KIND_FUND) return FUND_GAS;
        if (kind == KIND_PAY) return PAY_GAS;
        if (kind == KIND_SPLIT) return SPLIT_GAS;
        return EXDIV_GAS;
    }

    // ---------------------------------------------------------------- KARRYR Sync (splits)

    function _onSplitDeclared(LogRecord calldata log) internal {
        uint256 id = log.topic1;
        if (splits[id].state != 0) return;
        (uint256 num, uint256 den, uint256 eff) = abi.decode(log.data, (uint256, uint256, uint256));
        uint8 lastState = divs[lastCutId].state;
        if (activeSplit != 0 || armedId != 0 || lastState == FUNDING) {
            splits[id].state = S_REJECTED; // one corporate action at a time
            emit SplitState(id, S_REJECTED);
            return;
        }
        splits[id] = Split(S_DECLARED, 0, uint64(num), uint64(den), uint64(eff));
        activeSplit = id;
        emit SplitState(id, S_DECLARED);
        _syncCron();
    }

    function _onSplitAborted(uint256 id) internal {
        if (id != activeSplit) return;
        uint8 st = splits[id].state;
        if (st == S_DECLARED) {
            _splitEnd(id, S_ABORTED);
        } else if (st == S_PREPARING || st == S_PREPARED) {
            _splitStep(id, S_ABORTING, STEP_RESUME); // unpause, multiplier untouched
        } else {
            emit SplitAbortRefused(id, st); // forward-only after commit
        }
    }

    function _onSplitAck(bytes32 cmd) internal {
        uint256 id = activeSplit;
        Split storage sp = splits[id];
        uint8 step = _stepOf(sp.state);
        if (step == 0) return;
        if (cmd != splitCommandId(id, step, chainA) && cmd != splitCommandId(id, step, chainB)) return;
        if (++sp.acks < 2) return;
        sp.acks = 0;
        if (sp.state == S_PREPARING) {
            sp.state = S_PREPARED;
            emit SplitState(id, S_PREPARED);
        } else if (sp.state == S_COMMITTING) {
            multiplier = multiplier * sp.num / sp.den;
            emit MultiplierCommitted(id, multiplier);
            _splitStep(id, S_RESUMING, STEP_RESUME); // every chain acked the commit: now resume
        } else if (sp.state == S_RESUMING) {
            _splitEnd(id, S_DONE);
        } else if (sp.state == S_ABORTING) {
            _splitEnd(id, S_ABORTED);
        }
    }

    function _stepOf(uint8 st) internal pure returns (uint8) {
        if (st == S_PREPARING) return STEP_PREPARE;
        if (st == S_COMMITTING) return STEP_COMMIT;
        if (st == S_RESUMING || st == S_ABORTING) return STEP_RESUME;
        return 0;
    }

    function _splitStep(uint256 id, uint8 newState, uint8 step) internal {
        splits[id].state = newState;
        splits[id].acks = 0;
        emit SplitState(id, newState);
        _sendSplit(id, step, chainA, SPLIT_GAS);
        _sendSplit(id, step, chainB, SPLIT_GAS);
        emit SplitRequested(id << 8 | step, splitCommandId(id, step, chainA), chainA);
        emit SplitRequested(id << 8 | step, splitCommandId(id, step, chainB), chainB);
    }

    function _splitEnd(uint256 id, uint8 st) internal {
        splits[id].state = st;
        activeSplit = 0;
        emit SplitState(id, st);
        _syncCron();
    }

    function _sendSplit(uint256 id, uint8 step, uint256 c, uint64 gasLimit) internal {
        bytes32 cmd = splitCommandId(id, step, c);
        _issued(cmd, c, id);
        bytes memory payload;
        if (step == STEP_PREPARE) {
            payload = abi.encodeWithSignature("splitPrepare(address,bytes32,uint256)", address(0), cmd, id);
        } else if (step == STEP_COMMIT) {
            payload = abi.encodeWithSignature(
                "splitCommit(address,bytes32,uint256,uint256,uint256)",
                address(0),
                cmd,
                id,
                uint256(splits[id].num),
                uint256(splits[id].den)
            );
        } else {
            payload = abi.encodeWithSignature("splitResume(address,bytes32,uint256)", address(0), cmd, id);
        }
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: c, recipient: cfg[c].control, gasLimit: gasLimit, payload: payload
            })
        );
    }

    function _exDiv(uint256 id) internal {
        exDivSent[id] = true;
        _sendExDiv(id, chainA, EXDIV_GAS);
        _sendExDiv(id, chainB, EXDIV_GAS);
        emit ExDividendRequested(id, exDivCommandId(id, chainA), chainA);
        emit ExDividendRequested(id, exDivCommandId(id, chainB), chainB);
    }

    function _sendExDiv(uint256 id, uint256 c, uint64 gasLimit) internal {
        _issued(exDivCommandId(id, c), c, id);
        uint256 displayAps = divs[id].amountPerShare * 1e18 / multiplier;
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: c,
                recipient: cfg[c].control,
                gasLimit: gasLimit,
                payload: abi.encodeWithSignature(
                    "exDividend(address,bytes32,uint256,uint256)", address(0), exDivCommandId(id, c), id, displayAps
                )
            })
        );
    }

    function cmdSeqOf(uint256 c) external view returns (uint64) {
        return cmdSeq[c];
    }

    function _issued(bytes32 cmd, uint256 c, uint256 epoch) internal {
        emit CommandIssued(cmd, c, uint64(epoch), ++cmdSeq[c]);
    }

    function splitCommandId(uint256 actionId, uint8 step, uint256 chainId) public pure returns (bytes32) {
        return keccak256(abi.encode("SPLIT", actionId, step, chainId));
    }

    function exDivCommandId(uint256 actionId, uint256 chainId) public pure returns (bytes32) {
        return keccak256(abi.encode("EXDIV", actionId, chainId));
    }

    /// @notice Register a KARRYR Rights adapter (vesting, claim link, vault) as a custodian and follow its
    ///         Custody events. Owner only; done at deploy, before any shares move into the adapter.
    function addCustodian(uint256 c, address adapter) external {
        if (msg.sender != owner) revert NotOwner();
        if (cfg[c].stock == address(0) || isCustodian[c][adapter]) revert AlreadySet();
        isCustodian[c][adapter] = true;
        SYSTEM.subscribe(c, adapter, T_CUSTODY, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function setWatchdog(address w) external {
        if (msg.sender != owner) revert NotOwner();
        if (watchdog != address(0)) revert AlreadySet();
        watchdog = w;
    }

    function payCommandId(uint256 actionId, uint256 chainId) public pure returns (bytes32) {
        return keccak256(abi.encode("PAY", actionId, chainId));
    }

    function payPendingCount() external view returns (uint256) {
        return payPending.length;
    }

    function fundCommandId(uint256 actionId, uint256 chainId) public pure returns (bytes32) {
        return keccak256(abi.encode("FUND", actionId, chainId));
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

    function _sum(uint256[] memory a) internal pure returns (uint256 s) {
        for (uint256 i; i < a.length; i++) {
            s += a[i];
        }
    }

    function _i(uint256 v) internal pure returns (int256) {
        return int256(v);
    }

    function coverDebt() external {
        _coverDebt();
    }
}
