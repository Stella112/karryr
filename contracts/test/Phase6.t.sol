// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {WatchHarness} from "./WatchHarness.sol";
import {KarryrStock} from "../src/shared/KarryrStock.sol";
import {KarryrLending} from "../src/shared/KarryrLending.sol";
import {KarryrControl, IExDividend} from "../src/shared/KarryrControl.sol";
import {KarryrPool} from "../src/base/KarryrPool.sol";
import {KarryrOrders} from "../src/base/KarryrOrders.sol";
import {KarryrAlerts, IPriceSource} from "../src/base/KarryrAlerts.sol";
import {NaiveLending, IPoolPrice} from "../src/base/NaiveLending.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";

/// KARRYR Sync: 10-for-1 split prepare -> commit -> resume on both chains, matrix 10 (partial commit ack -> nobody
/// resumes), abort before commit only, step ordering at the Control, naive control market vs KarryrLending,
/// orders / alerts / pool rescale, dividend per-share conversion after a split, ex-dividend pool adjustment.
contract Phase6Test is WatchHarness {
    KarryrPool pool;
    KarryrOrders orders;
    KarryrAlerts alerts;
    NaiveLending naive;
    address chidi = makeAddr("chidi");
    address liq = makeAddr("liquidator");

    bytes4 constant SEL_PREP = bytes4(keccak256("splitPrepare(address,bytes32,uint256)"));
    bytes4 constant SEL_COMMIT = bytes4(keccak256("splitCommit(address,bytes32,uint256,uint256,uint256)"));
    bytes4 constant SEL_RESUME = bytes4(keccak256("splitResume(address,bytes32,uint256)"));

    function setUp() public override {
        super.setUp();
        vm.chainId(BASE);
        pool = new KarryrPool(a.stock, IERC20(address(a.cash)));
        orders = new KarryrOrders(a.stock, IERC20(address(a.cash)));
        alerts = new KarryrAlerts(IPriceSource(address(pool)));
        naive = new NaiveLending(IERC20(address(a.stock)), IERC20(address(a.cash)), IPoolPrice(address(pool)));
        a.lending.setControl(address(a.control));
        b.lending.setControl(address(b.control));
        pool.setControl(address(a.control));
        orders.setControl(address(a.control));
        alerts.setControl(address(a.control));
        address[] memory ta = new address[](4);
        ta[0] = address(a.lending);
        ta[1] = address(pool);
        ta[2] = address(orders);
        ta[3] = address(alerts);
        a.control.setSplitTargets(a.stock, ta, IExDividend(address(pool)));
        address[] memory tb = new address[](1);
        tb[0] = address(b.lending);
        vm.chainId(UNI);
        b.control.setSplitTargets(b.stock, tb, IExDividend(address(0)));
        vm.chainId(BASE);
        a.cash.mint(address(naive), RESERVE);

        // pool: 1000 shares + 100,000 kUSD -> $100 per share (the test contract is the LP)
        _issue(address(this), 1000e18);
        vm.chainId(BASE);
        a.cash.mint(address(this), 100_000e6);
        a.stock.approve(address(pool), type(uint256).max);
        a.cash.approve(address(pool), type(uint256).max);
        vm.recordLogs();
        pool.addLiquidity(1000e18, 100_000e6);
        _relay(vm.getRecordedLogs());
    }

    function _declareSplit(uint256 lead) internal returns (uint256 id, uint256 eff) {
        vm.chainId(BASE);
        eff = block.timestamp + lead;
        vm.recordLogs();
        id = issuer.declareSplit(10, 1, eff);
        _relay(vm.getRecordedLogs());
    }

    function _abort(uint256 id) internal {
        vm.chainId(BASE);
        vm.recordLogs();
        issuer.abortSplit(id);
        _relay(vm.getRecordedLogs());
    }

    function _sstate(uint256 id) internal view returns (uint8 st) {
        (st,,,,) = reg.splits(id);
    }

    /// Chidi: 200 kAAPL; 100 into KarryrLending, 100 into the naive market; borrows 4000 kUSD from each.
    function _chidiBorrows() internal {
        _issue(chidi, 200e18);
        vm.chainId(BASE);
        vm.recordLogs();
        vm.startPrank(chidi);
        a.stock.approve(address(a.lending), type(uint256).max);
        a.stock.approve(address(naive), type(uint256).max);
        a.lending.deposit(100e18);
        naive.deposit(100e18);
        a.lending.borrow(4000e6);
        naive.borrow(4000e6);
        vm.stopPrank();
        _relay(vm.getRecordedLogs());
    }

    function _runSplit(uint256 id, uint256 eff) internal {
        vm.warp(eff - 30);
        _tick(); // prepare -> both acked -> PREPARED
        assertEq(_sstate(id), reg.S_PREPARED());
        vm.warp(eff);
        _tick(); // commit -> both acked -> resume requested
        assertEq(_sstate(id), reg.S_RESUMING());
        _tick(); // resume delivered -> both acked -> DONE
        assertEq(_sstate(id), reg.S_DONE());
    }

    // ------------------------------------------------------------------ the 10-for-1 split, end to end

    function test_split10for1_naiveLiquidates_karryrDoesNot() public {
        _chidiBorrows();
        _issue(address(this), 10e18);
        vm.chainId(BASE);
        a.stock.approve(address(orders), type(uint256).max);
        vm.recordLogs();
        orders.place(10e18, 120e6); // sell 10 @ $120
        _relay(vm.getRecordedLogs());
        alerts.set(90e6, false); // alert when price <= $90
        assertFalse(a.lending.isLiquidatable(chidi));
        assertFalse(naive.isLiquidatable(chidi));
        uint256 valueBefore = a.lending.collateralValue(chidi);

        (uint256 id, uint256 eff) = _declareSplit(120);
        assertEq(_sstate(id), reg.S_DECLARED());
        _runSplit(id, eff);

        assertEq(a.stock.multiplier(), 10e18);
        assertEq(b.stock.multiplier(), 10e18);
        assertEq(reg.multiplier(), 10e18);
        assertEq(a.stock.balanceOf(chidi), 0, "all 200 deposited");
        assertEq(pool.price(), 10e6, "pool price rescaled: $10");
        assertEq(a.lending.price(), 10e6, "KARRYR reference price rescaled");
        assertEq(a.lending.collateralValue(chidi), valueBefore, "collateral value unchanged");
        assertFalse(a.lending.isLiquidatable(chidi), "KARRYR does not liquidate");
        assertTrue(naive.isLiquidatable(chidi), "naive control market liquidates");
        (, uint256 amt, uint256 lp,) = orders.orders(0);
        assertEq(amt, 100e18);
        assertEq(lp, 12e6);
        (, uint256 thr,,) = alerts.alerts(0);
        assertEq(thr, 9e6);
        vm.expectRevert(KarryrAlerts.NotCrossed.selector);
        alerts.check(0); // $10 is not below $9: no false trigger

        a.cash.mint(liq, 8000e6);
        vm.startPrank(liq);
        a.cash.approve(address(naive), type(uint256).max);
        a.cash.approve(address(a.lending), type(uint256).max);
        naive.liquidate(chidi);
        vm.expectRevert(KarryrLending.Healthy.selector);
        a.lending.liquidate(chidi);
        vm.stopPrank();
        assertFalse(a.stock.paused());
        assertFalse(b.stock.paused());
    }

    function test_pausedBetweenPrepareAndResume_repayStaysOpen() public {
        _chidiBorrows();
        (uint256 id, uint256 eff) = _declareSplit(120);
        vm.warp(eff - 30);
        _tick();
        assertEq(_sstate(id), reg.S_PREPARED());
        assertTrue(a.stock.paused());
        assertTrue(b.stock.paused());
        vm.chainId(BASE);
        vm.prank(chidi);
        vm.expectRevert(KarryrLending.IsPaused.selector);
        a.lending.borrow(1);
        vm.expectRevert(KarryrPool.IsPaused.selector);
        pool.swapCashForShares(1e6, 0);
        vm.expectRevert(KarryrStock.IsPaused.selector);
        a.stock.transferRaw(chidi, 1);
        a.cash.mint(chidi, 100e6);
        vm.startPrank(chidi);
        a.cash.approve(address(a.lending), type(uint256).max);
        a.lending.repay(chidi, 100e6); // repay is never paused
        vm.stopPrank();
        assertEq(a.lending.debt(chidi), 3900e6);
    }

    // ------------------------------------------------------------------ matrix 10

    function test_m10_commitPartiallyAcked_noChainResumes() public {
        _chidiBorrows();
        (uint256 id, uint256 eff) = _declareSplit(120);
        vm.warp(eff - 30);
        _tick();
        _drop(UNI, SEL_COMMIT, 1);
        vm.warp(eff);
        uint256 n0 = sys.cbCount();
        _tick();
        assertEq(_sstate(id), reg.S_COMMITTING(), "waiting for Unichain");
        assertEq(a.stock.multiplier(), 10e18, "Base committed");
        assertEq(b.stock.multiplier(), 1e18, "Unichain commit starved");
        assertEq(_countSel(SEL_RESUME, n0), 0, "no resume requested");
        assertTrue(a.stock.paused(), "Base does not resume alone");
        assertTrue(b.stock.paused());
        vm.warp(block.timestamp + 30);
        _tick();
        assertTrue(a.stock.paused(), "still paused before the resend");

        vm.warp(block.timestamp + wd.ACK_TIMEOUT());
        _tick(); // watchdog re-sends the Unichain commit; both acked -> resume requested
        assertEq(b.stock.multiplier(), 10e18);
        assertEq(_sstate(id), reg.S_RESUMING());
        _tick();
        assertEq(_sstate(id), reg.S_DONE());
        assertFalse(a.stock.paused());
        assertFalse(b.stock.paused());
    }

    /// Live finding (kTSLA): both chains committed, but Unichain's Ack was dropped while the Register was in debt, so no
    /// chain resumed. Anyone can call Control.reAck to re-announce it.
    function test_commitAckLost_reAckResumes() public {
        _chidiBorrows();
        (uint256 id, uint256 eff) = _declareSplit(120);
        vm.warp(eff - 30);
        _tick();
        vm.warp(eff);
        vm.recordLogs();
        _cron();
        _relay(vm.getRecordedLogs());
        Vm.Log[] memory got = _deliver();
        bytes32 ackT = keccak256("Ack(bytes32,uint256)");
        bytes32 lostCmd;
        uint256 k;
        Vm.Log[] memory kept = new Vm.Log[](got.length);
        for (uint256 i; i < got.length; i++) {
            if (got[i].emitter == address(b.control) && got[i].topics[0] == ackT) lostCmd = got[i].topics[1];
            else kept[k++] = got[i];
        }
        assembly { mstore(kept, k) }
        _relay(kept);
        assertTrue(lostCmd != bytes32(0), "Unichain acked on chain");
        assertEq(a.stock.multiplier(), 10e18);
        assertEq(b.stock.multiplier(), 10e18, "both committed");
        assertEq(_sstate(id), reg.S_COMMITTING(), "Register missed Unichain's Ack");
        assertTrue(b.stock.paused());

        vm.chainId(UNI);
        vm.expectRevert(abi.encodeWithSelector(KarryrControl.NotExecuted.selector, bytes32(uint256(1))));
        b.control.reAck(bytes32(uint256(1)));
        vm.recordLogs();
        b.control.reAck(lostCmd); // anyone
        b.control.reAck(lostCmd); // repeat is harmless
        _relay(vm.getRecordedLogs());
        assertEq(_sstate(id), reg.S_RESUMING());
        _tick();
        assertEq(_sstate(id), reg.S_DONE());
        assertFalse(a.stock.paused());
        assertFalse(b.stock.paused());
        assertEq(b.stock.multiplier(), 10e18, "committed once");
    }

    // ------------------------------------------------------------------ abort

    function test_abortBeforeCommit_unpausesMultiplierUnchanged() public {
        (uint256 id, uint256 eff) = _declareSplit(120);
        vm.warp(eff - 30);
        _tick();
        assertTrue(a.stock.paused());
        _abort(id);
        assertEq(_sstate(id), reg.S_ABORTING());
        _tick();
        assertEq(_sstate(id), reg.S_ABORTED());
        assertFalse(a.stock.paused());
        assertFalse(b.stock.paused());
        assertEq(a.stock.multiplier(), 1e18);
        assertEq(reg.activeSplit(), 0);
        vm.warp(eff + 10);
        _tick();
        assertEq(a.stock.multiplier(), 1e18, "no commit after abort");
    }

    function test_abortWhileDeclared_noCommands() public {
        (uint256 id,) = _declareSplit(300);
        uint256 n0 = sys.cbCount();
        _abort(id);
        assertEq(_sstate(id), reg.S_ABORTED());
        assertEq(sys.cbCount(), n0);
    }

    function test_abortAfterCommit_refused_forwardOnly() public {
        (uint256 id, uint256 eff) = _declareSplit(120);
        vm.warp(eff - 30);
        _tick();
        _drop(UNI, SEL_COMMIT, 1);
        vm.warp(eff);
        _tick();
        assertEq(_sstate(id), reg.S_COMMITTING());
        _abort(id);
        assertEq(_sstate(id), reg.S_COMMITTING(), "abort refused after commit");
        vm.warp(block.timestamp + wd.ACK_TIMEOUT());
        _tick();
        _tick();
        assertEq(_sstate(id), reg.S_DONE());
        assertEq(b.stock.multiplier(), 10e18);
    }

    // ------------------------------------------------------------------ Control step order

    function test_control_stepOrder_latePrepareCannotRepause() public {
        bytes32 c1 = keccak256("commit-first");
        vm.chainId(UNI);
        vm.prank(proxy);
        vm.expectRevert(abi.encodeWithSelector(KarryrControl.StepOrder.selector, 77, 0));
        b.control.splitCommit(address(reg), c1, 77, 10, 1);
        vm.prank(proxy);
        b.control.splitResume(address(reg), keccak256("resume"), 77);
        vm.prank(proxy);
        vm.expectRevert(abi.encodeWithSelector(KarryrControl.StepOrder.selector, 77, 3));
        b.control.splitPrepare(address(reg), keccak256("late-prepare"), 77);
        assertFalse(b.stock.paused());
    }

    // ------------------------------------------------------------------ dividends around a split

    function test_dividendRejectedDuringSplit_andSplitRejectedWhileArmed() public {
        (uint256 sid,) = _declareSplit(300);
        vm.chainId(BASE);
        vm.recordLogs();
        uint256 did = issuer.declareDividend(500_000, block.timestamp + 20, block.timestamp + 100);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        vm.recordLogs();
        _relay(logs);
        (uint8 dst,,,,,,,,,) = reg.divs(did);
        assertEq(dst, 0, "dividend not armed during a split");
        _abort(sid);

        vm.chainId(BASE);
        vm.recordLogs();
        issuer.declareDividend(500_000, block.timestamp + 20, block.timestamp + 100);
        _relay(vm.getRecordedLogs());
        (uint256 sid2,) = _declareSplit(300);
        assertEq(_sstate(sid2), reg.S_REJECTED(), "split rejected while a dividend is armed");
    }

    function test_dividendAfterSplit_perDisplayShare() public {
        _issue(alice, 100e18); // 100 shares
        (uint256 id, uint256 eff) = _declareSplit(120);
        _runSplit(id, eff);
        assertEq(a.stock.balanceOf(alice), 1000e18, "1000 shares after 10-for-1");
        vm.chainId(BASE);
        uint256 rt = block.timestamp + 20;
        vm.recordLogs();
        uint256 did = issuer.declareDividend(50_000, rt, rt + 100); // 0.05 kUSD per (post-split) share
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _tick();
        assertEq(a.payout.entitlement(did, alice), 50e6, "1000 shares x 0.05 = 50 kUSD");
    }

    function test_exDividend_poolPriceDropsByDividend() public {
        _issue(alice, 100e18);
        vm.chainId(BASE);
        uint256 rt = block.timestamp + 20;
        vm.recordLogs();
        uint256 did = issuer.declareDividend(2e6, rt, rt + 100); // $2 per share
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 10);
        _tick(); // ex-date tick before the cut
        assertTrue(reg.exDivSent(did));
        assertEq(pool.price(), 98e6, "price falls by exactly the dividend");
        assertEq(pool.lpExDividendOwed(), 2000e6);
        vm.warp(rt + 60);
        _tick();
        (uint8 st,,,,,,,,,) = reg.divs(did);
        assertEq(st, reg.OPEN());
        assertEq(a.payout.entitlement(did, address(pool)), 2000e6, "the pool, as a holder, is paid its dividend");
    }

    // ------------------------------------------------------------------ gas

    function test_gas_splitReactPathsUnderBudget() public {
        (uint256 id, uint256 eff) = _declareSplit(120);
        sys.setLight(true);
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        vm.warp(eff - 30);
        vm.chainId(LASNA);
        vm.prank(SYS);
        uint256 g = gasleft();
        reg.react(r);
        uint256 used = g - gasleft();
        emit log_named_uint("split prepare tick estimate", used + 2 * 60_000);
        assertLt(used + 2 * 60_000, 700_000);
        assertEq(_sstate(id), reg.S_PREPARING());
        // the Ack that completes the commit step requests the two resume callbacks
        IReactive.LogRecord memory ack;
        ack.chainId = BASE;
        ack.contractAddress = address(a.control);
        ack.topic0 = uint256(keccak256("Ack(bytes32,uint256)"));
        ack.topic1 = uint256(reg.splitCommandId(id, 1, BASE));
        ack.topic2 = BASE;
        vm.prank(SYS);
        reg.react(ack);
        ack.chainId = UNI;
        ack.contractAddress = address(b.control);
        ack.topic1 = uint256(reg.splitCommandId(id, 1, UNI));
        vm.prank(SYS);
        g = gasleft();
        reg.react(ack);
        used = g - gasleft();
        emit log_named_uint("split step-ack estimate", used);
        assertLt(used, 700_000);
    }
}
