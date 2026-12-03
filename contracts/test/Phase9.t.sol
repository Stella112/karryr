// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test, Vm} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockSystem} from "./MockSystem.sol";
import {KUSD} from "../src/shared/KUSD.sol";
import {KarryrRateSwap, IAaveDebtIndex} from "../src/base/KarryrRateSwap.sol";
import {KarryrRateAgent} from "../src/reactive/KarryrRateAgent.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

contract MockAaveIndex {
    uint256 public idx = 1.25e27;

    function set(uint256 v) external {
        idx = v;
    }

    function getReserveNormalizedVariableDebt(address) external view returns (uint256) {
        return idx;
    }
}

/// P2 fixed-rate lock: KarryrRateSwap (Base) + KarryrRateAgent (Lasna calculation agent).
contract Phase9Test is Test {
    address constant SYS = 0x8888888888888888888888888888888888888888;
    address constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;
    uint256 constant BASE = 84532;
    uint256 constant LASNA = 5318007;
    uint256 constant RAY = 1e27;
    uint256 constant PERIOD = 120;
    address constant USDC = address(0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f);

    MockSystem sys;
    KUSD cash;
    MockAaveIndex aave;
    KarryrRateSwap swap;
    KarryrRateAgent agent;
    address proxy = makeAddr("proxy");
    address fixedPayer = makeAddr("fixedPayer"); // a variable borrower locking a fixed rate
    address floatPayer = makeAddr("floatPayer");
    address buyer = makeAddr("buyer");
    uint256 cbDone;
    uint256 batch;

    function setUp() public {
        vm.etch(SYS, address(new MockSystem()).code);
        sys = MockSystem(payable(SYS));
        vm.chainId(BASE);
        cash = new KUSD();
        aave = new MockAaveIndex();
        uint64 n = vm.getNonce(address(this));
        address agentAddr = vm.computeCreateAddress(address(this), n + 1);
        swap = new KarryrRateSwap(proxy, agentAddr, IERC20(address(cash)), IAaveDebtIndex(address(aave)), USDC);
        vm.chainId(LASNA);
        agent = new KarryrRateAgent(BASE, address(aave), USDC, address(swap));
        assertEq(address(agent), agentAddr);
        vm.chainId(BASE);
        cash.mint(fixedPayer, 10_000e6);
        cash.mint(floatPayer, 10_000e6);
        vm.prank(fixedPayer);
        cash.approve(address(swap), type(uint256).max);
        vm.prank(floatPayer);
        cash.approve(address(swap), type(uint256).max);
    }

    // ------------------------------------------------------------------ plumbing

    function _react(IReactive.LogRecord memory r) internal {
        uint256 prev = block.chainid;
        vm.chainId(LASNA);
        vm.prank(SYS);
        agent.react(r);
        vm.chainId(prev);
    }

    function _relay(Vm.Log[] memory logs) internal {
        batch++;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != address(swap)) continue;
            IReactive.LogRecord memory r;
            r.chainId = BASE;
            r.contractAddress = address(swap);
            r.topic0 = uint256(logs[i].topics[0]);
            if (logs[i].topics.length > 1) r.topic1 = uint256(logs[i].topics[1]);
            if (logs[i].topics.length > 2) r.topic2 = uint256(logs[i].topics[2]);
            r.data = logs[i].data;
            r.txHash = uint256(keccak256(abi.encode(batch, i)));
            r.logIndex = i;
            bytes32 t = logs[i].topics[0];
            if (
                t == keccak256("SwapStarted(uint256,uint256,uint256,uint256,uint256,uint256,uint256)")
                    || t == keccak256("Settled(uint256,uint256,uint256,uint256,uint256,int256,uint256)")
                    || t == keccak256("SwapClosed(uint256,uint8,uint256)")
            ) _react(r);
        }
    }

    /// Aave ReserveDataUpdated for USDC: (liquidityRate, stableBorrowRate, variableBorrowRate, liquidityIndex, variableBorrowIndex)
    function _aaveUpdate(uint256 index, uint256 rate) internal {
        IReactive.LogRecord memory r;
        r.chainId = BASE;
        r.contractAddress = address(aave);
        r.topic0 = uint256(keccak256("ReserveDataUpdated(address,uint256,uint256,uint256,uint256,uint256)"));
        r.topic1 = uint256(uint160(USDC));
        r.data = abi.encode(uint256(0), uint256(0), rate, uint256(0), index);
        _react(r);
    }

    function _cron() internal {
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        _react(r);
    }

    function _deliver(bool expectOk) internal {
        vm.recordLogs();
        uint256 n = sys.cbCount();
        for (; cbDone < n; cbDone++) {
            ISystemContract.CallbackConfiguration_V_1_0 memory c = sys.cb(cbDone);
            bytes memory p = c.payload;
            assembly { mstore(add(p, 36), sload(agent.slot)) }
            vm.chainId(c.chainId);
            vm.prank(proxy);
            (bool ok,) = c.recipient.call{gas: c.gasLimit - 181_000}(p);
            assertEq(ok, expectOk, "callback outcome");
        }
        _relay(vm.getRecordedLogs());
    }

    function _tick() internal {
        _cron();
        _deliver(true);
    }

    function _open(uint256 notional, uint256 fixedBps, uint256 periods, uint256 maint, uint256 mFixed, uint256 mFloat)
        internal
        returns (uint256 id)
    {
        vm.chainId(BASE);
        vm.prank(fixedPayer);
        id = swap.open(notional, fixedBps, PERIOD, periods, maint, mFixed);
        vm.recordLogs();
        vm.prank(floatPayer);
        swap.accept(id, mFloat);
        _relay(vm.getRecordedLogs());
    }

    // ------------------------------------------------------------------ math

    function test_compounded_matchesAaveSeriesAndVector() public view {
        assertEq(agent.compounded(5e25, 100, 100), RAY);
        // python reference (x = r*dt/Y; 1 + x + x^2/2 + x^3/6, half-up rayMul), r = 5.348814331891604313309376e24, dt = 22
        uint256 r = 5348814331891604313309376;
        uint256 x = r * 22 / 365 days;
        uint256 x2 = (x * x + RAY / 2) / RAY;
        uint256 x3 = (x2 * x + RAY / 2) / RAY;
        assertEq(agent.compounded(r, 0, 22), RAY + x + x2 / 2 + x3 / 6);
        // one year at 5%: e^0.05 = 1.051271096..., third-order series 1.051270833...
        uint256 c = agent.compounded(5e25, 0, 365 days);
        assertApproxEqRel(c, 1.0512708333e27, 1e9);
    }

    // ------------------------------------------------------------------ full life: 3 periods to maturity

    function test_swap_threePeriods_toMaturity_positionTransferable() public {
        uint256 rate = 0.0535e27; // 5.35% variable
        _aaveUpdate(1.25e27, rate);
        uint256 id = _open(1_000_000e6, 400, 3, 1e6, 100e6, 100e6); // fixed 4% vs ~5.35% floating
        assertEq(agent.liveCount(), 1);
        assertTrue(agent.cronOn());
        assertEq(swap.ownerOf(0), fixedPayer);
        assertEq(swap.ownerOf(1), floatPayer);
        uint256 start = swap.swaps(id).start;

        vm.warp(start + PERIOD - 1);
        _tick();
        assertEq(swap.swaps(id).settled, 0, "not before the period end");

        uint256 paidToFixed;
        for (uint256 k = 1; k <= 3; k++) {
            vm.warp(start + k * PERIOD);
            uint256 expIdx = agent.indexAt(start + k * PERIOD);
            uint256 prev = swap.swaps(id).lastIndex;
            uint256 before = cash.balanceOf(k == 3 ? buyer : fixedPayer);
            _tick();
            assertEq(swap.swaps(id).settled, k);
            assertEq(swap.swaps(id).lastIndex, expIdx, "index from the agent");
            uint256 fl = 1_000_000e6 * expIdx / prev - 1_000_000e6;
            uint256 fx = swap.fixedLeg(id);
            assertGt(fl, fx, "floating above fixed: the fixed payer receives the difference");
            paidToFixed += fl - fx;
            if (k < 3) assertEq(cash.balanceOf(fixedPayer) - before, fl - fx);
            if (k == 2) {
                vm.prank(fixedPayer);
                swap.transferFrom(fixedPayer, buyer, 0); // sell the fixed position mid-life
            }
        }
        assertEq(swap.swaps(id).status, swap.CLOSED());
        assertEq(agent.liveCount(), 0);
        assertFalse(agent.cronOn(), "cron off with no live swap");
        assertEq(cash.balanceOf(address(swap)), 0, "margins returned");
        assertEq(cash.balanceOf(floatPayer), 10_000e6 - paidToFixed, "floating payer paid exactly the net");
    }

    // ------------------------------------------------------------------ margin call -> unwind

    function test_marginCall_thenUnwind() public {
        _aaveUpdate(1.25e27, 0.05e27);
        // fixed 50% vs ~5% floating: the fixed payer loses ~0.17 kUSD a period on 1M notional
        uint256 id = _open(1_000_000e6, 5000, 5, 0.25e6, 0.35e6, 10e6);
        uint256 start = swap.swaps(id).start;
        vm.warp(start + PERIOD);
        vm.recordLogs();
        _cron();
        _deliver(true);
        KarryrRateSwap.Swap memory s = swap.swaps(id);
        assertEq(s.settled, 1);
        assertLt(s.margin[0], s.maintenance, "fixed payer below maintenance");
        assertEq(s.calledAt[0], 1, "margin call at settlement 1");
        vm.warp(start + 2 * PERIOD);
        _tick();
        s = swap.swaps(id);
        assertEq(s.status, swap.UNWOUND(), "unmet margin call unwinds");
        assertEq(cash.balanceOf(address(swap)), 0, "remaining margins returned");
        assertEq(agent.liveCount(), 0);
    }

    function test_marginCall_metByTopUp_continues() public {
        _aaveUpdate(1.25e27, 0.05e27);
        uint256 id = _open(1_000_000e6, 5000, 3, 0.25e6, 0.35e6, 10e6);
        uint256 start = swap.swaps(id).start;
        vm.warp(start + PERIOD);
        _tick();
        assertEq(swap.swaps(id).calledAt[0], 1);
        vm.prank(fixedPayer);
        swap.topUp(id, 0, 1e6);
        assertEq(swap.swaps(id).calledAt[0], 0, "call cleared");
        vm.warp(start + 2 * PERIOD);
        _tick();
        assertEq(swap.swaps(id).status, swap.LIVE());
        assertEq(swap.swaps(id).settled, 2);
    }

    // ------------------------------------------------------------------ destination checks

    function test_settle_rejectsWrongMathPeriodAndSender() public {
        _aaveUpdate(1.25e27, 0.05e27);
        uint256 id = _open(1_000_000e6, 400, 3, 1e6, 100e6, 100e6);
        uint256 start = swap.swaps(id).start;
        uint256 i0 = swap.swaps(id).lastIndex;
        uint256 fx = swap.fixedLeg(id);
        vm.chainId(BASE);
        vm.warp(start + PERIOD);
        vm.startPrank(proxy);
        vm.expectRevert(abi.encodeWithSelector(KarryrRateSwap.FixedLegMismatch.selector, fx, fx + 1));
        swap.settle(address(agent), id, 1, i0 + 1e18, 0, fx + 1);
        vm.expectRevert(abi.encodeWithSelector(KarryrRateSwap.FloatingLegMismatch.selector, swap.floatingLeg(1_000_000e6, i0, i0 + 1e20), 7));
        swap.settle(address(agent), id, 1, i0 + 1e20, 7, fx);
        vm.expectRevert(abi.encodeWithSelector(KarryrRateSwap.WrongPeriod.selector, 1, 2));
        swap.settle(address(agent), id, 2, i0, 0, fx);
        vm.expectRevert();
        swap.settle(address(0xBAD), id, 1, i0, 0, fx); // not the agent's rvm id
        vm.stopPrank();
        vm.warp(start + PERIOD - 1);
        vm.prank(proxy);
        vm.expectRevert(KarryrRateSwap.TooEarly.selector);
        swap.settle(address(agent), id, 1, i0, 0, fx);
        vm.expectRevert();
        swap.settle(address(agent), id, 1, i0, 0, fx); // not via the callback proxy
    }

    // ------------------------------------------------------------------ resend with the same index, stepped gas

    function test_agent_resendsSameIndex_steppedGas_thenGivesUp() public {
        _aaveUpdate(1.25e27, 0.05e27);
        uint256 id = _open(1_000_000e6, 400, 3, 1e6, 100e6, 100e6);
        uint256 start = swap.swaps(id).start;
        vm.warp(start + PERIOD);
        _cron(); // request 1 (not delivered: lost)
        uint256 n0 = sys.cbCount();
        assertEq(sys.cb(n0 - 1).gasLimit, 1_000_000);
        _aaveUpdate(1.3e27, 0.05e27); // a newer observation must not change the pending settlement
        vm.warp(block.timestamp + 89);
        _cron();
        assertEq(sys.cbCount(), n0, "no resend before 90 s");
        vm.warp(block.timestamp + 1);
        _cron();
        assertEq(sys.cbCount(), n0 + 1);
        assertEq(sys.cb(n0).gasLimit, 1_500_000, "1.5x");
        assertEq(keccak256(sys.cb(n0).payload), keccak256(sys.cb(n0 - 1).payload), "same settlement, same index");
        vm.warp(block.timestamp + 90);
        _cron();
        assertEq(sys.cb(n0 + 1).gasLimit, 2_000_000, "2x");
        vm.warp(block.timestamp + 90);
        vm.recordLogs();
        _cron();
        assertEq(sys.cbCount(), n0 + 2, "no fourth attempt");
        cbDone = sys.cbCount() - 1;
        _deliver(true); // the last copy lands
        assertEq(swap.swaps(id).settled, 1);
    }

    function test_agent_ignoresOtherReserves() public {
        IReactive.LogRecord memory r;
        r.chainId = BASE;
        r.contractAddress = address(aave);
        r.topic0 = uint256(keccak256("ReserveDataUpdated(address,uint256,uint256,uint256,uint256,uint256)"));
        r.topic1 = uint256(uint160(address(0xBEEF)));
        r.data = abi.encode(uint256(0), uint256(0), uint256(1), uint256(0), uint256(9e27));
        _react(r);
        assertEq(agent.obsCount(), 0);
    }

    // ------------------------------------------------------------------ gas

    function test_gas_agentTickEightSwapsUnderBudget() public {
        _aaveUpdate(1.25e27, 0.05e27);
        for (uint256 i; i < 8; i++) {
            _open(1_000_000e6, 400, 3, 1e6, 100e6, 100e6);
        }
        vm.warp(block.timestamp + PERIOD);
        sys.setLight(true);
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        vm.chainId(LASNA);
        vm.prank(SYS);
        uint256 g = gasleft();
        agent.react(r);
        uint256 used = g - gasleft();
        emit log_named_uint("rate agent tick (4 settlements, 8 live swaps) estimate", used + 4 * 60_000);
        assertLt(used + 4 * 60_000, 700_000);
        assertEq(sys.lightCount(), 4, "at most 4 settlements per tick");
    }
}
