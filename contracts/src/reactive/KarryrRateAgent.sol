// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib/base/AbstractReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// @title KarryrRateAgent — P2: the Reactive calculation agent for KarryrRateSwap.
/// @notice Follows Aave v3's ReserveDataUpdated for the USDC reserve on Base Sepolia (variableBorrowIndex and
///         variableBorrowRate) and the swap contract's SwapStarted / Settled / SwapClosed events. Every period end
///         it computes the Aave variable debt index AT that time — the last observed index compounded at the last
///         observed rate (1 + x + x^2/2 + x^3/6, matching Aave to 1 ray-wei) — accrues
///         the floating leg (notional x index ratio), the fixed leg (notional x fixedBps x period / year), and
///         calls settle() on Base. Unconfirmed settlements are re-sent (same index) with stepped gas, up to 3 tries.
///         Cron10 is subscribed only while a swap is live.
///         Approximation (documented): a Reactive log carries no block timestamp, so an index observation is dated
///         when the agent receives it; the error is (rate x delivery latency), about 1e-8 relative for seconds of
///         latency. The live run measures it against Aave's getReserveNormalizedVariableDebt.
contract KarryrRateAgent is AbstractReactive {
    address internal constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;
    uint256 internal constant T_RDU =
        uint256(keccak256("ReserveDataUpdated(address,uint256,uint256,uint256,uint256,uint256)"));
    uint256 internal constant T_STARTED =
        uint256(keccak256("SwapStarted(uint256,uint256,uint256,uint256,uint256,uint256,uint256)"));
    uint256 internal constant T_SETTLED =
        uint256(keccak256("Settled(uint256,uint256,uint256,uint256,uint256,int256,uint256)"));
    uint256 internal constant T_CLOSED = uint256(keccak256("SwapClosed(uint256,uint8,uint256)"));

    uint256 internal constant RAY = 1e27;
    uint256 internal constant HALF_RAY = 0.5e27;
    uint256 public constant YEAR = 365 days;
    uint64 public constant SETTLE_GAS = 1_000_000;
    uint256 public constant RESEND_AFTER = 90;
    uint8 public constant MAX_ATTEMPTS = 3;
    uint256 public constant MAX_PER_TICK = 4; // ~100k per settlement request: 4 fit the 700k react budget

    struct Obs {
        uint256 index; // ray
        uint256 rate; // ray, per year
        uint64 t; // Lasna receive time
    }

    struct S {
        uint128 notional;
        uint32 fixedBps;
        uint32 period;
        uint16 periods;
        uint16 nextK;
        uint8 attempts;
        bool active;
        uint64 start;
        uint64 requestedAt;
        uint256 indexPrev;
        uint256 pendingIndex;
    }

    uint256 public immutable chain;
    address public immutable aavePool;
    address public immutable usdc;
    address public immutable rateSwap;

    Obs[8] public obs;
    uint256 public obsCount; // total observations ever; ring index = n % 8
    mapping(uint256 => S) public swaps;
    uint256[] public live;
    bool public cronOn;

    event IndexObserved(uint256 index, uint256 rate, uint256 time);
    event SettleRequested(uint256 indexed id, uint256 indexed k, uint256 periodEnd, uint256 indexEnd, uint256 floatingAmt, uint256 fixedAmt, uint8 attempt);
    event SettleConfirmed(uint256 indexed id, uint256 indexed k);
    event SwapTracked(uint256 indexed id, uint256 startIndex);
    event SwapDone(uint256 indexed id, uint8 status);
    event SettleGaveUp(uint256 indexed id, uint256 indexed k);
    event CronSet(bool on);

    error UnknownLog();

    constructor(uint256 chain_, address aavePool_, address usdc_, address rateSwap_) payable {
        chain = chain_;
        aavePool = aavePool_;
        usdc = usdc_;
        rateSwap = rateSwap_;
        SYSTEM.subscribe(chain_, aavePool_, T_RDU, uint256(uint160(usdc_)), REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chain_, rateSwap_, T_STARTED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chain_, rateSwap_, T_SETTLED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(chain_, rateSwap_, T_CLOSED, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function react(LogRecord calldata log) external onlySystem {
        if (log.contractAddress == CRON_EMITTER && log.topic0 == CRON10) {
            _tick();
        } else if (log.chainId != chain) {
            revert UnknownLog();
        } else if (log.contractAddress == aavePool && log.topic0 == T_RDU) {
            if (address(uint160(log.topic1)) != usdc) return;
            (,, uint256 varRate,, uint256 varIndex) = abi.decode(log.data, (uint256, uint256, uint256, uint256, uint256));
            obs[obsCount % 8] = Obs(varIndex, varRate, uint64(block.timestamp));
            obsCount++;
            emit IndexObserved(varIndex, varRate, block.timestamp);
        } else if (log.contractAddress == rateSwap && log.topic0 == T_STARTED) {
            uint256 id = log.topic1;
            (uint256 notional, uint256 fixedBps, uint256 start, uint256 period, uint256 periods, uint256 startIndex) =
                abi.decode(log.data, (uint256, uint256, uint256, uint256, uint256, uint256));
            if (swaps[id].nextK != 0) return;
            swaps[id] = S(uint128(notional), uint32(fixedBps), uint32(period), uint16(periods), 1, 0, true, uint64(start), 0, startIndex, 0);
            live.push(id);
            emit SwapTracked(id, startIndex);
        } else if (log.contractAddress == rateSwap && log.topic0 == T_SETTLED) {
            S storage s = swaps[log.topic1];
            if (log.topic2 != s.nextK) return;
            (uint256 indexEnd,,,,) = abi.decode(log.data, (uint256, uint256, uint256, int256, uint256));
            s.indexPrev = indexEnd;
            s.nextK++;
            s.attempts = 0;
            s.requestedAt = 0;
            emit SettleConfirmed(log.topic1, log.topic2);
        } else if (log.contractAddress == rateSwap && log.topic0 == T_CLOSED) {
            uint256 id = log.topic1;
            if (!swaps[id].active) return;
            swaps[id].active = false;
            (uint8 status,) = abi.decode(log.data, (uint8, uint256));
            _drop(id);
            emit SwapDone(id, status);
        } else {
            revert UnknownLog();
        }
        _syncCron();
    }

    function _tick() internal {
        uint256 n = live.length;
        if (n > MAX_PER_TICK) n = MAX_PER_TICK;
        for (uint256 i; i < n; i++) {
            uint256 id = live[i];
            S storage s = swaps[id];
            uint256 due = uint256(s.start) + uint256(s.nextK) * s.period;
            if (block.timestamp < due) continue;
            if (s.requestedAt != 0 && block.timestamp < s.requestedAt + RESEND_AFTER) continue;
            if (s.attempts >= MAX_ATTEMPTS) {
                emit SettleGaveUp(id, s.nextK);
                continue;
            }
            if (s.attempts == 0) s.pendingIndex = indexAt(due); // resends reuse the same index
            uint256 fl = s.pendingIndex <= s.indexPrev ? 0 : uint256(s.notional) * s.pendingIndex / s.indexPrev - s.notional;
            uint256 fx = uint256(s.notional) * s.fixedBps * s.period / (10_000 * YEAR);
            s.attempts++;
            s.requestedAt = uint64(block.timestamp);
            SYSTEM.requestCallbackV_1_0(
                ISystemContract.CallbackConfiguration_V_1_0({
                    chainId: chain,
                    recipient: rateSwap,
                    gasLimit: SETTLE_GAS * (uint64(s.attempts) + 1) / 2,
                    payload: abi.encodeWithSignature(
                        "settle(address,uint256,uint256,uint256,uint256,uint256)", address(0), id, s.nextK, s.pendingIndex, fl, fx
                    )
                })
            );
            emit SettleRequested(id, s.nextK, due, s.pendingIndex, fl, fx, s.attempts);
        }
    }

    /// @notice Aave variable debt index at time t from the latest observation at or before t (or the earliest one).
    function indexAt(uint256 t) public view returns (uint256) {
        uint256 n = obsCount < 8 ? obsCount : 8;
        if (n == 0) return 0;
        Obs memory best;
        Obs memory earliest;
        for (uint256 i; i < n; i++) {
            Obs memory o = obs[i];
            if (earliest.t == 0 || o.t < earliest.t) earliest = o;
            if (o.t <= t && o.t >= best.t) best = o;
        }
        if (best.t == 0) return earliest.index;
        return _rayMul(compounded(best.rate, best.t, t), best.index);
    }

    /// @dev Compounded interest factor 1 + x + x^2/2 + x^3/6 with x = rate * dt / year (ray). Checked against Aave
    ///      on Base Sepolia (getReserveNormalizedVariableDebt vs stored index/rate/lastUpdateTimestamp, 2026-12-03):
    ///      equal to within 1 ray-wei (1e-27 relative); the exact rounding of this Aave version is UNVERIFIED.
    function compounded(uint256 rate, uint256 from, uint256 to) public pure returns (uint256) {
        uint256 dt = to - from;
        if (dt == 0) return RAY;
        uint256 x = rate * dt / YEAR;
        uint256 x2 = _rayMul(x, x);
        uint256 x3 = _rayMul(x2, x);
        return RAY + x + x2 / 2 + x3 / 6;
    }

    function _rayMul(uint256 a, uint256 b) internal pure returns (uint256) {
        return (a * b + HALF_RAY) / RAY;
    }

    function _drop(uint256 id) internal {
        uint256 n = live.length;
        for (uint256 i; i < n; i++) {
            if (live[i] == id) {
                live[i] = live[n - 1];
                live.pop();
                return;
            }
        }
    }

    function _syncCron() internal {
        bool need = live.length != 0;
        if (need == cronOn) return;
        cronOn = need;
        if (need) SYSTEM.subscribe(block.chainid, CRON_EMITTER, CRON10, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        else SYSTEM.unsubscribe(block.chainid, CRON_EMITTER, CRON10, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit CronSet(need);
    }

    function liveCount() external view returns (uint256) {
        return live.length;
    }

    function coverDebt() external {
        _coverDebt();
    }
}
