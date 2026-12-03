// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {WatchHarness} from "./WatchHarness.sol";
import {KUSD} from "../src/shared/KUSD.sol";
import {KarryrControl, IExDividend} from "../src/shared/KarryrControl.sol";
import {KarryrPool} from "../src/base/KarryrPool.sol";
import {KarryrOptions} from "../src/shared/KarryrOptions.sol";
import {KarryrMandates} from "../src/base/KarryrMandates.sol";
import {KarryrUsdRouter} from "../src/base/KarryrUsdRouter.sol";
import {IAavePool} from "../src/interfaces/IAavePool.sol";
import {IReinvestPool} from "../src/base/KarryrMandates.sol";
import {KarryrRateSwap, IAaveDebtIndex, IIncomeMandates} from "../src/base/KarryrRateSwap.sol";

contract FixedIndex {
    uint256 public idx = 1.25e27;

    function set(uint256 v) external {
        idx = v;
    }

    function getReserveNormalizedVariableDebt(address) external view returns (uint256) {
        return idx;
    }
}

/// Matches the description: Cron100 while waiting / Cron10 near the action, ex-date on both chains, epoch + seq on
/// every command, options rescaled on a split, other income (rate lock) routed through a mandate.
contract Phase10Test is WatchHarness {
    uint256 constant CRON100 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    KarryrPool poolA;
    KarryrPool poolB;
    KarryrOptions optA;
    KarryrOptions optB;

    function setUp() public override {
        super.setUp();
        vm.chainId(BASE);
        poolA = new KarryrPool(a.stock, IERC20(address(a.cash)));
        optA = new KarryrOptions(a.stock, IERC20(address(a.cash)));
        vm.chainId(UNI);
        poolB = new KarryrPool(b.stock, IERC20(address(b.cash)));
        optB = new KarryrOptions(b.stock, IERC20(address(b.cash)));
        a.lending.setControl(address(a.control));
        b.lending.setControl(address(b.control));
        poolA.setControl(address(a.control));
        optA.setControl(address(a.control));
        poolB.setControl(address(b.control));
        optB.setControl(address(b.control));
        address[] memory ta = new address[](3);
        ta[0] = address(a.lending);
        ta[1] = address(poolA);
        ta[2] = address(optA);
        vm.chainId(BASE);
        a.control.setSplitTargets(a.stock, ta, IExDividend(address(poolA)));
        address[] memory tb = new address[](3);
        tb[0] = address(b.lending);
        tb[1] = address(poolB);
        tb[2] = address(optB);
        vm.chainId(UNI);
        b.control.setSplitTargets(b.stock, tb, IExDividend(address(poolB)));
        // pools: 1000 shares + 100,000 kUSD on each chain ($100)
        _seedPool(true);
        _seedPool(false);
    }

    function _seedPool(bool onBase) internal {
        if (onBase) {
            _issue(address(this), 1000e18);
            vm.chainId(BASE);
            a.cash.mint(address(this), 100_000e6);
            a.stock.approve(address(poolA), type(uint256).max);
            a.cash.approve(address(poolA), type(uint256).max);
            vm.recordLogs();
            poolA.addLiquidity(1000e18, 100_000e6);
            _relay(vm.getRecordedLogs());
        } else {
            _issue(address(this), 1000e18);
            _relay(_bridgeAtoB(address(this), 1000e18, address(this)));
            vm.warp(block.timestamp + DELAY);
            _tick();
            vm.chainId(UNI);
            b.cash.mint(address(this), 100_000e6);
            b.stock.approve(address(poolB), type(uint256).max);
            b.cash.approve(address(poolB), type(uint256).max);
            vm.recordLogs();
            poolB.addLiquidity(1000e18, 100_000e6);
            _relay(vm.getRecordedLogs());
        }
    }

    uint256 payLag = 120;

    function _declareDiv(uint256 lead, uint256 aps) internal returns (uint256 id, uint256 rt) {
        vm.chainId(BASE);
        rt = block.timestamp + lead;
        vm.recordLogs();
        id = issuer.declareDividend(aps, rt, rt + payLag);
        _relay(vm.getRecordedLogs());
    }

    function _lastCronSub() internal view returns (uint256 t0) {
        uint256 n = sys.subCount();
        for (uint256 i = n; i > 0; i--) {
            (, address c, uint256 t,,,) = sys.subs(i - 1);
            if (c == CRON_EMITTER && sys.subBy(i - 1) == address(reg)) return t;
        }
    }

    // ------------------------------------------------------------------ scheduled ticks

    function test_cron_slowWhileWaiting_fastNearTheCut_offWhenIdle() public {
        _tick(); // settle setup
        payLag = 3600; // pay an hour after the record date
        (uint256 id, uint256 rt) = _declareDiv(3600, 500_000); // record date in an hour
        assertEq(reg.cronMode(), 1, "Cron100 while waiting");
        assertEq(_lastCronSub(), CRON100);
        vm.warp(rt - 239);
        _tick(); // a slow tick inside the window switches to fast
        assertEq(reg.cronMode(), 2, "Cron10 near the record time");
        assertEq(_lastCronSub(), CRON10);
        vm.warp(rt + 60);
        _tick();
        _tick();
        (uint8 st,,,,,,,,,) = reg.divs(id);
        assertEq(st, reg.OPEN());
        assertEq(reg.cronMode(), 1, "back to Cron100 until the pay time");
        vm.warp(rt + 3600 + 60);
        _tick();
        _tick();
        _tick();
        assertEq(reg.cronMode(), 0, "off when nothing is pending");
    }

    // ------------------------------------------------------------------ ex-date on both chains

    function test_exDividend_bothChainsPoolsRepriced() public {
        _tick();
        (, uint256 rt) = _declareDiv(20, 2e6); // $2 a share
        vm.warp(rt + 10);
        _tick();
        assertEq(poolA.price(), 98e6, "Base pool at ex-date");
        assertEq(poolB.price(), 98e6, "Unichain pool at ex-date");
    }

    // ------------------------------------------------------------------ epoch + seq

    function test_everyCommandCarriesEpochAndSeq() public {
        vm.recordLogs();
        _tick();
        (uint256 id, uint256 rt) = _declareDiv(20, 500_000);
        vm.warp(rt + 60);
        vm.recordLogs();
        _cron();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 t = keccak256("CommandIssued(bytes32,uint256,uint64,uint64)");
        uint256 seen;
        uint64 lastSeqA;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != address(reg) || logs[i].topics[0] != t) continue;
            (uint64 epoch, uint64 seq) = abi.decode(logs[i].data, (uint64, uint64));
            assertEq(epoch, id);
            if (uint256(logs[i].topics[2]) == BASE) {
                assertGt(seq, lastSeqA, "seq increases per chain");
                lastSeqA = seq;
            }
            seen++;
        }
        assertGe(seen, 2, "fund commands to both chains carry epoch + seq");
        assertEq(reg.cmdSeqOf(BASE), lastSeqA);
    }

    // ------------------------------------------------------------------ options rescaled on a split

    function test_optionsRescaledOnSplit_bothChains() public {
        _tick();
        vm.chainId(BASE);
        _issue(address(this), 10e18);
        vm.chainId(BASE);
        a.stock.approve(address(optA), type(uint256).max);
        vm.recordLogs();
        optA.write(alice, 10e18, 120e6, uint64(block.timestamp + 30 days)); // call: 10 @ $120
        _relay(vm.getRecordedLogs());
        vm.chainId(BASE);
        uint256 eff = block.timestamp + 120;
        vm.recordLogs();
        uint256 sid = issuer.declareSplit(10, 1, eff);
        _relay(vm.getRecordedLogs());
        vm.warp(eff - 30);
        _tick();
        vm.chainId(BASE);
        vm.expectRevert(KarryrOptions.IsPaused.selector);
        optA.write(alice, 1, 1, uint64(block.timestamp + 1 days));
        vm.warp(eff);
        _tick();
        _tick();
        (uint8 st,,,,) = reg.splits(sid);
        assertEq(st, reg.S_DONE());
        (,, uint256 amt, uint256 strike,,) = optA.options(0);
        assertEq(amt, 100e18, "10 -> 100 shares");
        assertEq(strike, 12e6, "$120 -> $12");
        assertFalse(optB.paused());
        assertEq(b.stock.multiplier(), 10e18);
    }

    function test_options_exerciseAndReclaim() public {
        _tick();
        _issue(address(this), 11e18);
        vm.chainId(BASE);
        a.stock.approve(address(optA), type(uint256).max);
        uint256 id = optA.write(alice, 10e18, 120e6, uint64(block.timestamp + 1 days));
        a.cash.mint(alice, 1200e6);
        vm.startPrank(alice);
        a.cash.approve(address(optA), type(uint256).max);
        optA.exercise(id);
        vm.stopPrank();
        assertEq(a.stock.balanceOf(alice), 10e18);
        assertEq(a.cash.balanceOf(address(this)), 1200e6);
        uint256 id2 = optA.write(alice, 1e18, 1e6, uint64(block.timestamp + 1 days));
        vm.expectRevert(KarryrOptions.NotExpired.selector);
        optA.reclaim(id2);
        vm.warp(block.timestamp + 1 days + 1);
        optA.reclaim(id2);
    }

    // ------------------------------------------------------------------ other income through a mandate

    function test_rateLockIncome_routedThroughMandate() public {
        vm.chainId(BASE);
        KUSD usdc = new KUSD();
        KarryrUsdRouter router = new KarryrUsdRouter(IERC20(address(a.cash)), IERC20(address(usdc)));
        KarryrMandates m = new KarryrMandates(IERC20(address(a.cash)), IERC20(address(usdc)), IAavePool(address(0)), router, IReinvestPool(address(poolA)));
        FixedIndex idx = new FixedIndex();
        address agent = makeAddr("agent");
        KarryrRateSwap swap = new KarryrRateSwap(proxy, agent, IERC20(address(a.cash)), IAaveDebtIndex(address(idx)), address(usdc));
        swap.setMandates(IIncomeMandates(address(m)));
        m.setIncomeSource(address(swap), true);
        address saver = makeAddr("saver");
        vm.prank(bob);
        m.setMandate(0, 0, 10_000, saver); // bob: 100% of income to savings
        a.cash.mint(alice, 1_000e6);
        a.cash.mint(bob, 1_000e6);
        vm.prank(bob);
        a.cash.approve(address(swap), type(uint256).max);
        vm.prank(alice);
        a.cash.approve(address(swap), type(uint256).max);
        vm.prank(bob); // bob locks a fixed rate: fixed payer, receives floating
        uint256 sid = swap.open(1_000_000e6, 100, 120, 2, 1e6, 100e6);
        vm.prank(alice);
        swap.accept(sid, 100e6);
        uint256 i0 = idx.idx();
        idx.set(i0 + i0 / 100_000); // floating accrues 0.001% in the period (~10 kUSD), above the fixed leg
        vm.warp(block.timestamp + 120);
        uint256 i1 = idx.idx();
        uint256 fl = swap.floatingLeg(1_000_000e6, i0, i1);
        uint256 fx = swap.fixedLeg(sid);
        vm.prank(proxy);
        swap.settle(agent, sid, 1, i1, fl, fx);
        assertEq(a.cash.balanceOf(saver), fl - fx, "bob's net receipt followed his mandate to savings");
    }
}
