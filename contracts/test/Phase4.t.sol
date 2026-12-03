// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Harness} from "./Harness.sol";
import {KUSD} from "../src/shared/KUSD.sol";
import {KarryrPayout, IMandates} from "../src/shared/KarryrPayout.sol";
import {KarryrMandates} from "../src/base/KarryrMandates.sol";
import {KarryrUsdRouter} from "../src/base/KarryrUsdRouter.sol";
import {IAavePool} from "../src/interfaces/IAavePool.sol";
import {IReinvestPool} from "../src/base/KarryrMandates.sol";
import {KarryrPool} from "../src/base/KarryrPool.sol";

/// Minimal stand-in for Aave v3 IPool.repay (variable debt only): repays min(debt, amount), pulls exactly that,
/// reverts with no debt (Aave: NO_DEBT_OF_SELECTED_TYPE). Live behaviour is checked against the real pool.
contract MockAavePool {
    mapping(address => uint256) public debt;
    bool public paused;

    event Repay(address indexed reserve, address indexed user, address indexed repayer, uint256 amount, bool useATokens);

    function setDebt(address u, uint256 d) external {
        debt[u] = d;
    }

    function setPaused(bool p) external {
        paused = p;
    }

    function repay(address asset, uint256 amount, uint256 mode, address onBehalfOf) external returns (uint256) {
        require(!paused, "RESERVE_PAUSED");
        require(mode == 2, "MODE");
        uint256 d = debt[onBehalfOf];
        require(d > 0, "NO_DEBT_OF_SELECTED_TYPE");
        uint256 r = amount < d ? amount : d;
        debt[onBehalfOf] = d - r;
        IERC20(asset).transferFrom(msg.sender, address(this), r);
        emit Repay(asset, onBehalfOf, msg.sender, r, false);
        return r;
    }
}

/// KARRYR Mandates: matrix 9 (80/20 exact, rounding residual) and 11 (two cycles, no user action), plus the
/// keeperless pay-time command and every repay failure path.
contract Phase4Test is Harness {
    uint256 constant APS = 500_000; // 0.5 kUSD per share
    KUSD usdc;
    MockAavePool pool;
    KarryrUsdRouter router;
    KarryrMandates mandates;
    KarryrPool kpool; // demo kAAPL/kUSD pool for reinvest (Phase 8)
    address savings = makeAddr("savings");
    address carol = makeAddr("carol");

    function setUp() public override {
        super.setUp();
        vm.chainId(BASE);
        usdc = new KUSD();
        pool = new MockAavePool();
        router = new KarryrUsdRouter(IERC20(address(a.cash)), IERC20(address(usdc)));
        kpool = new KarryrPool(a.stock, IERC20(address(a.cash)));
        mandates = new KarryrMandates(
            IERC20(address(a.cash)), IERC20(address(usdc)), IAavePool(address(pool)), router, IReinvestPool(address(kpool))
        );
        mandates.setPayout(address(a.payout));
        a.payout.setMandates(IMandates(address(mandates)));
        usdc.mint(address(router), 100_000e6);
        // pool liquidity: 1000 kAAPL + 100,000 kUSD ($100/share); the test contract is the LP
        _issue(address(this), 1000e18);
        vm.chainId(BASE);
        a.cash.mint(address(this), 100_000e6);
        a.stock.approve(address(kpool), type(uint256).max);
        a.cash.approve(address(kpool), type(uint256).max);
        vm.recordLogs();
        kpool.addLiquidity(1000e18, 100_000e6);
        _relay(vm.getRecordedLogs());
    }

    function _declare(uint256 rtIn) internal returns (uint256 id, uint256 rt, uint256 pt) {
        vm.chainId(BASE);
        rt = block.timestamp + rtIn;
        pt = rt + 120;
        vm.recordLogs();
        id = issuer.declareDividend(APS, rt, pt);
        _relay(vm.getRecordedLogs());
    }

    function _tick() internal {
        _cron();
        _relay(_deliverCallbacks());
    }

    function _mandate(address who, uint16 repay, uint16 save, address to) internal {
        vm.chainId(BASE);
        vm.prank(who);
        mandates.setMandate(repay, 0, save, to);
    }

    function _state(uint256 id) internal view returns (uint8 st) {
        (st,,,,,,,,,) = reg.divs(id);
    }

    /// Declare -> cut -> open -> pay-time command, driven by cron ticks only (no pushPay, no claim).
    function _cycle() internal returns (uint256 id) {
        uint256 rt;
        uint256 pt;
        (id, rt, pt) = _declare(20);
        vm.warp(rt + 60);
        _tick();
        assertEq(_state(id), reg.OPEN());
        vm.warp(pt + 59);
        _tick();
        assertEq(_state(id), reg.OPEN(), "not paid before payTime + margin");
        vm.warp(pt + 60);
        _tick();
    }

    // ------------------------------------------------------------------ setMandate validation

    function test_setMandate_validation() public {
        vm.startPrank(alice);
        vm.expectRevert(KarryrMandates.BadSplit.selector);
        mandates.setMandate(8000, 0, 1000, savings);
        mandates.setMandate(8000, 2000, 0, address(0)); // reinvest is available from Phase 8
        vm.expectRevert(KarryrMandates.NoSavingsAddress.selector);
        mandates.setMandate(8000, 0, 2000, address(0));
        mandates.setMandate(10_000, 0, 0, address(0));
        assertTrue(mandates.isMandated(alice));
        mandates.clearMandate();
        assertFalse(mandates.isMandated(alice));
        vm.stopPrank();
    }

    function test_onlyPayoutExecutes_onlySelfRepays() public {
        vm.expectRevert(KarryrMandates.NotPayout.selector);
        mandates.execute(1, alice, 1);
        vm.expectRevert(KarryrMandates.OnlySelf.selector);
        mandates.repayLeg(alice, 1);
        vm.expectRevert(KarryrMandates.AlreadySet.selector);
        mandates.setPayout(address(1));
        vm.expectRevert(KarryrPayout.AlreadySet.selector);
        a.payout.setMandates(IMandates(address(1)));
        vm.chainId(BASE);
        vm.expectRevert(KarryrPayout.NotControl.selector);
        a.payout.payAll(1);
    }

    // ------------------------------------------------------------------ matrix 9: 80/20 exact

    function test_m9_mandate8020_exactAmounts_autoPaid() public {
        _issue(alice, 100e18); // entitlement 50 kUSD
        _issue(carol, 30e18); // no mandate: 15 kUSD to wallet
        pool.setDebt(alice, 1000e6);
        _mandate(alice, 8000, 2000, savings);
        uint256 id = _cycle();

        assertEq(pool.debt(alice), 1000e6 - 40e6, "Aave debt falls by exactly 80%");
        assertEq(a.cash.balanceOf(savings), 10e6, "20% to savings");
        assertEq(a.cash.balanceOf(alice), 0, "no rounding residual for 50e6");
        assertEq(a.cash.balanceOf(carol), 15e6, "unmandated holder paid to wallet");
        assertEq(usdc.balanceOf(address(mandates)), 0);
        assertEq(a.cash.balanceOf(address(mandates)), 0);
        assertEq(_state(id), reg.CLOSED(), "closed with no user action");
        assertTrue(a.payout.isPaid(id, alice));
    }

    function test_m9_nonRoundSplit_everyUnitAccounted() public {
        _issue(alice, 3e18 + 2e12); // entitlement 1_500_001
        pool.setDebt(alice, 1000e6);
        _mandate(alice, 3333, 6667, savings);
        uint256 id = _cycle();
        uint256 amount = 1_500_001;
        uint256 repaid = 1000e6 - pool.debt(alice);
        uint256 saved = a.cash.balanceOf(savings);
        uint256 residual = a.cash.balanceOf(alice);
        assertEq(a.payout.entitlement(id, alice), amount);
        assertEq(repaid, amount * 3333 / 10_000);
        assertEq(saved, amount * 6667 / 10_000);
        assertEq(residual, amount - repaid - saved);
        assertEq(repaid + saved + residual, amount, "every unit accounted");
        assertEq(_state(id), reg.CLOSED());
    }

    function test_m9_oddAmountResidualGoesToWallet() public {
        _issue(alice, 1e18 + 2e12); // entitlement 500_001
        pool.setDebt(alice, 1000e6);
        _mandate(alice, 8000, 2000, savings);
        _cycle();
        // repay floor(400_000.8)=400_000, save floor(100_000.2)=100_000, residual 1
        assertEq(1000e6 - pool.debt(alice), 400_000);
        assertEq(a.cash.balanceOf(savings), 100_000);
        assertEq(a.cash.balanceOf(alice), 1, "rounding residual to the holder");
    }

    // ------------------------------------------------------------------ matrix 11: two cycles, no user action

    function test_m11_twoConsecutiveCycles_mandateRunsBothTimes() public {
        _issue(alice, 100e18);
        pool.setDebt(alice, 1000e6);
        _mandate(alice, 10_000, 0, address(0));
        uint256 id1 = _cycle();
        assertEq(pool.debt(alice), 950e6);
        uint256 id2 = _cycle();
        assertEq(pool.debt(alice), 900e6, "second dividend repaid again, no user action");
        assertEq(_state(id1), reg.CLOSED());
        assertEq(_state(id2), reg.CLOSED());
        assertFalse(reg.cronOn(), "cron off when nothing is pending");
    }

    // ------------------------------------------------------------------ failure paths never block the payout

    function test_noDebt_repayLegFallsBackToWallet() public {
        _issue(alice, 100e18);
        _issue(carol, 20e18);
        _mandate(alice, 8000, 2000, savings);
        uint256 id = _cycle();
        assertEq(a.cash.balanceOf(alice), 40e6, "repay share returned to wallet");
        assertEq(a.cash.balanceOf(savings), 10e6);
        assertEq(a.cash.balanceOf(carol), 10e6, "other holders unaffected");
        assertEq(usdc.balanceOf(address(mandates)), 0);
        assertEq(_state(id), reg.CLOSED());
    }

    function test_debtSmallerThanRepay_leftoverUsdcToHolder() public {
        _issue(alice, 100e18);
        pool.setDebt(alice, 15e6);
        _mandate(alice, 10_000, 0, address(0));
        _cycle();
        assertEq(pool.debt(alice), 0);
        assertEq(usdc.balanceOf(alice), 35e6, "unused USDC returned");
        assertEq(usdc.balanceOf(address(mandates)), 0);
    }

    function test_routerFloatShort_fallsBackToWallet() public {
        vm.chainId(BASE);
        uint256 drain = usdc.balanceOf(address(router)) - 1e6;
        vm.prank(address(router));
        usdc.transfer(address(0xdead), drain);
        _issue(alice, 100e18);
        pool.setDebt(alice, 1000e6);
        _mandate(alice, 10_000, 0, address(0));
        uint256 id = _cycle();
        assertEq(pool.debt(alice), 1000e6);
        assertEq(a.cash.balanceOf(alice), 50e6);
        assertEq(_state(id), reg.CLOSED());
    }

    function test_aavePaused_fallsBackToWallet() public {
        _issue(alice, 100e18);
        pool.setDebt(alice, 1000e6);
        pool.setPaused(true);
        _mandate(alice, 10_000, 0, address(0));
        _cycle();
        assertEq(a.cash.balanceOf(alice), 50e6);
        assertEq(usdc.balanceOf(address(router)), 100_000e6, "router rolled back");
    }

    // ------------------------------------------------------------------ pay-time command on both chains

    function test_payTimeCommand_paysBothChains_andIsIdempotent() public {
        _issue(alice, 100e18);
        _relay(_bridgeAtoB(alice, 40e18, bob));
        vm.warp(block.timestamp + DELAY);
        _tick();
        uint256 id = _cycle();
        assertEq(a.cash.balanceOf(alice), 30e6);
        assertEq(b.cash.balanceOf(bob), 20e6);
        assertEq(_state(id), reg.CLOSED());
        // a duplicate pay command is a no-op (Control dedupe + isPaid)
        vm.chainId(BASE);
        vm.prank(address(a.control));
        a.payout.payAll(id);
        assertEq(a.cash.balanceOf(alice), 30e6);
    }

    function test_mandateSetAfterRecordTime_stillApplies() public {
        _issue(alice, 100e18);
        pool.setDebt(alice, 1000e6);
        (uint256 id, uint256 rt, uint256 pt) = _declare(20);
        vm.warp(rt + 60);
        _tick();
        _mandate(alice, 10_000, 0, address(0)); // instruction is read at pay time
        vm.warp(pt + 60);
        _tick();
        assertEq(pool.debt(alice), 950e6);
        assertEq(_state(id), reg.CLOSED());
    }

    // ------------------------------------------------------------------ gas: pay command with a full chain of mandates

    function test_gas_payAllSixteenMandatesUnderPayGas() public {
        _issue(alice, 1000e18);
        for (uint256 i; i < 13; i++) {
            address u = address(uint160(0x3000 + i));
            vm.chainId(BASE);
            vm.recordLogs();
            vm.prank(alice);
            a.stock.transferRaw(u, 10e18);
            _relay(vm.getRecordedLogs());
            pool.setDebt(u, 1000e6);
            _mandate(u, 8000, 2000, savings);
        }
        pool.setDebt(alice, 1000e6);
        _mandate(alice, 8000, 2000, savings);
        (uint256 id, uint256 rt, uint256 pt) = _declare(20);
        vm.warp(rt + 60);
        _tick();
        assertEq(_state(id), reg.OPEN());
        vm.warp(pt + 60);
        vm.chainId(BASE);
        vm.prank(address(a.control));
        uint256 g = gasleft();
        a.payout.payAll(id);
        uint256 used = g - gasleft();
        emit log_named_uint("payAll gas, 14 mandated holders + LP + pool = 16 holders (mock Aave)", used);
        assertTrue(a.payout.isPaid(id, address(uint160(0x3000))), "payAll actually paid");
        assertEq(pool.debt(alice), 1000e6 - 348e6, "alice 870 shares -> 435 kUSD -> 348 repaid");
        assertLt(used, reg.PAY_GAS() - PROXY_OVERHEAD);
    }

    // ================================================================== Phase 8: mandate options

    function _mandate3(address who, uint16 repay, uint16 reinvest, uint16 save, address to) internal {
        vm.chainId(BASE);
        vm.prank(who);
        mandates.setMandate(repay, reinvest, save, to);
    }

    function test_p8_reinvestAndSavings_oneCycle() public {
        _issue(alice, 100e18); // 50 kUSD
        _mandate3(alice, 0, 6000, 4000, savings); // 60% reinvest, 40% savings
        uint256 sharesBefore = a.stock.balanceOf(alice);
        uint256 expectedOut = kpool.reserveShares() * 30e6 / (kpool.reserveCash() + 30e6);
        uint256 id = _cycle();
        assertEq(a.cash.balanceOf(savings), 20e6, "40% to savings");
        assertEq(a.stock.balanceOf(alice) - sharesBefore, expectedOut, "30 kUSD bought kAAPL from the pool");
        assertEq(a.cash.balanceOf(alice), 0);
        assertEq(a.cash.balanceOf(address(mandates)), 0);
        assertEq(a.stock.balanceOf(address(mandates)), 0, "no shares stuck in Mandates");
        assertEq(_state(id), reg.CLOSED());
    }

    function test_p8_allThreeOptions_exactSplit() public {
        _issue(alice, 100e18); // 50 kUSD
        pool.setDebt(alice, 1000e6);
        _mandate3(alice, 5000, 3000, 2000, savings);
        _cycle();
        assertEq(1000e6 - pool.debt(alice), 25e6, "50% repays Aave");
        assertEq(a.cash.balanceOf(savings), 10e6, "20% savings");
        assertGt(a.stock.balanceOf(alice), 100e18, "30% reinvested into kAAPL");
    }

    function test_p8_reinvestedSharesCountForTheNextDividend() public {
        _issue(alice, 100e18);
        _mandate3(alice, 0, 10_000, 0, address(0));
        _cycle();
        uint256 sharesAfter1 = a.stock.rawBalanceOf(alice);
        assertGt(sharesAfter1, 100e18);
        uint256 id2 = _cycle();
        assertEq(a.payout.entitlement(id2, alice), sharesAfter1 * 500_000 / 1e18, "next record date sees the reinvested shares");
    }

    function test_p8_reinvestFailsWhenPoolEmpty_fallsBackToWallet() public {
        // drain the pool's cash side so a swap returns nothing useful: remove liquidity by swapping all shares in
        _issue(alice, 100e18);
        _mandate3(alice, 0, 10_000, 0, address(0));
        vm.chainId(BASE);
        KarryrPool empty = new KarryrPool(a.stock, IERC20(address(a.cash)));
        KarryrMandates m2 = new KarryrMandates(
            IERC20(address(a.cash)), IERC20(address(usdc)), IAavePool(address(pool)), router, IReinvestPool(address(empty))
        );
        // m2 has no payout wiring; exercise the leg directly: an empty pool makes the swap revert (division by zero)
        vm.prank(address(m2));
        vm.expectRevert();
        m2.reinvestLeg(alice, 1e6);
        // through the live payout path the fallback is covered by the paused-pool test below
    }

    function test_p8_reinvestDuringPausedPool_fallsBackToWallet() public {
        kpool.setControl(address(this));
        _issue(alice, 100e18);
        _mandate3(alice, 0, 7000, 3000, savings);
        (uint256 id, uint256 rt, uint256 pt) = _declare(20);
        vm.warp(rt + 60);
        _tick();
        vm.chainId(BASE);
        kpool.setSplitPaused(1, true); // e.g. a split in progress
        vm.warp(pt + 60);
        _tick();
        assertEq(a.cash.balanceOf(alice), 35e6, "reinvest share returned to the wallet");
        assertEq(a.cash.balanceOf(savings), 15e6);
        assertEq(a.stock.rawBalanceOf(alice), 100e18, "no shares bought");
        assertEq(_state(id), reg.CLOSED());
    }
}
