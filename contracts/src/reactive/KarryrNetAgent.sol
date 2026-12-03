// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib/base/AbstractReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// @title KarryrNetAgent — P2: nets dividend cash between two chains so only the difference moves.
/// @notice Follows CashRequested on both chains' KarryrCashNet. When the oldest pending request is WINDOW old, it
///         closes a batch with every pending request (up to MAX_PER_SIDE per direction) and sends each chain one
///         settle(): pay the incoming recipients, settle the outgoing requests. Gross A->B = X and B->A = Y; only
///         |X - Y| leaves a chain's float. A batch not confirmed by BatchSettled on both chains within RESEND_AFTER
///         is re-sent (same batch, same content, stepped gas, max 3). Cron10 only while requests are pending or a
///         batch is open.
contract KarryrNetAgent is AbstractReactive {
    address internal constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;
    uint256 internal constant T_REQ = uint256(keccak256("CashRequested(uint256,address,address,uint256,uint256)"));
    uint256 internal constant T_DONE = uint256(keccak256("BatchSettled(uint256,uint256,uint256,int256)"));

    uint256 public constant WINDOW = 60;
    uint256 public constant MAX_PER_SIDE = 10;
    uint256 public constant RESEND_AFTER = 90;
    uint8 public constant MAX_ATTEMPTS = 3;
    uint64 public constant SETTLE_GAS = 800_000;

    struct P {
        uint256 id;
        address to;
        uint256 amount;
    }

    uint256 public immutable chainA;
    uint256 public immutable chainB;
    address public immutable netA;
    address public immutable netB;

    // append-only request lists; [next, length) is pending, a batch is the range [lo, hi) (no copying)
    P[] internal _reqA; // requests on chain A (to recipients on B)
    P[] internal _reqB;
    uint256 public nextA;
    uint256 public nextB;
    uint256 public loA;
    uint256 public hiA;
    uint256 public loB;
    uint256 public hiB;
    uint256 public oldestPending; // receive time of the oldest pending request
    mapping(bytes32 => bool) internal _seen;

    // the open batch (one at a time)
    uint256 public batchId;
    bool public batchOpen;
    uint8 public attempts;
    uint64 public sentAt;
    bool public doneA;
    bool public doneB;
    bool public cronOn;

    event Netted(uint256 indexed batchId, uint256 grossAtoB, uint256 grossBtoA, uint256 netAmount, bool netFromA, uint8 attempt);
    event BatchConfirmed(uint256 indexed batchId, uint256 chainId);
    event BatchClosed(uint256 indexed batchId);
    event GaveUp(uint256 indexed batchId);
    event CronSet(bool on);

    error UnknownLog();

    constructor(uint256 chainA_, address netA_, uint256 chainB_, address netB_) payable {
        chainA = chainA_;
        chainB = chainB_;
        netA = netA_;
        netB = netB_;
        SYSTEM.subscribe(chainA_, netA_, T_REQ, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainB_, netB_, T_REQ, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainA_, netA_, T_DONE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chainB_, netB_, T_DONE, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function pendingCounts() external view returns (uint256, uint256) {
        return (_reqA.length - nextA, _reqB.length - nextB);
    }

    function react(LogRecord calldata log) external onlySystem {
        if (log.contractAddress == CRON_EMITTER && log.topic0 == CRON10) {
            _tick();
        } else if (log.topic0 == T_REQ && ((log.chainId == chainA && log.contractAddress == netA) || (log.chainId == chainB && log.contractAddress == netB))) {
            bytes32 key = keccak256(abi.encode(log.chainId, log.topic1));
            if (_seen[key]) return;
            _seen[key] = true;
            (uint256 amount,) = abi.decode(log.data, (uint256, uint256));
            P memory p = P(log.topic1, address(uint160(log.topic3)), amount);
            if (_reqA.length == nextA && _reqB.length == nextB) oldestPending = block.timestamp;
            if (log.chainId == chainA) _reqA.push(p);
            else _reqB.push(p);
        } else if (log.topic0 == T_DONE && ((log.chainId == chainA && log.contractAddress == netA) || (log.chainId == chainB && log.contractAddress == netB))) {
            if (!batchOpen || log.topic1 != batchId) return;
            if (log.chainId == chainA) doneA = true;
            else doneB = true;
            emit BatchConfirmed(batchId, log.chainId);
            if (doneA && doneB) {
                batchOpen = false;
                emit BatchClosed(batchId);
            }
        } else {
            revert UnknownLog();
        }
        _syncCron();
    }

    function _tick() internal {
        if (batchOpen) {
            if (block.timestamp < sentAt + RESEND_AFTER) return;
            if (attempts >= MAX_ATTEMPTS) {
                emit GaveUp(batchId);
                return;
            }
            _send();
            return;
        }
        uint256 pa = _reqA.length - nextA;
        uint256 pb = _reqB.length - nextB;
        if (pa == 0 && pb == 0) return;
        if (block.timestamp < oldestPending + WINDOW) return;
        batchId++;
        loA = nextA;
        hiA = nextA + (pa < MAX_PER_SIDE ? pa : MAX_PER_SIDE);
        loB = nextB;
        hiB = nextB + (pb < MAX_PER_SIDE ? pb : MAX_PER_SIDE);
        nextA = hiA;
        nextB = hiB;
        if (_reqA.length != nextA || _reqB.length != nextB) oldestPending = block.timestamp;
        batchOpen = true;
        doneA = false;
        doneB = false;
        attempts = 0;
        _send();
    }

    function _send() internal {
        attempts++;
        sentAt = uint64(block.timestamp);
        uint64 gasLimit = SETTLE_GAS * (uint64(attempts) + 1) / 2;
        (uint256[] memory idsA, address[] memory tosA, uint256[] memory amtsA, uint256 x) = _split(_reqA, loA, hiA);
        (uint256[] memory idsB, address[] memory tosB, uint256[] memory amtsB, uint256 y) = _split(_reqB, loB, hiB);
        if (!doneA) _request(chainA, netA, idsA, tosB, amtsB, gasLimit); // A settles its outgoing, pays B's requests
        if (!doneB) _request(chainB, netB, idsB, tosA, amtsA, gasLimit);
        emit Netted(batchId, x, y, x > y ? x - y : y - x, x >= y, attempts);
    }

    function _request(uint256 c, address net, uint256[] memory outIds, address[] memory tos, uint256[] memory amts, uint64 g)
        internal
    {
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: c,
                recipient: net,
                gasLimit: g,
                payload: abi.encodeWithSignature(
                    "settle(address,uint256,uint256[],address[],uint256[])", address(0), batchId, outIds, tos, amts
                )
            })
        );
    }

    function _split(P[] storage ps, uint256 lo, uint256 hi)
        internal
        view
        returns (uint256[] memory ids, address[] memory tos, uint256[] memory amts, uint256 sum)
    {
        uint256 n = hi - lo;
        ids = new uint256[](n);
        tos = new address[](n);
        amts = new uint256[](n);
        for (uint256 i; i < n; i++) {
            P storage q = ps[lo + i];
            ids[i] = q.id;
            tos[i] = q.to;
            amts[i] = q.amount;
            sum += q.amount;
        }
    }

    function _syncCron() internal {
        bool need = batchOpen || _reqA.length != nextA || _reqB.length != nextB;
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
