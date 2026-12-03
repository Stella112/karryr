// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {Harness} from "./Harness.sol";
import {KarryrWatchdog} from "../src/reactive/KarryrWatchdog.sol";
import {KarryrRegister} from "../src/reactive/KarryrRegister.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// KARRYR Watchdog: matrix 7 (failed fund callback -> resend, no double funding), gas stepping, Stuck,
/// mint and pay recovery, Ack-before-request ordering, per-tick limits, react gas.
contract Phase5Test is Harness {
    uint256 constant APS = 500_000;
    KarryrWatchdog wd;
    address carol = makeAddr("carol");

    // failure injection: the next `dropLeft` callbacks matching (dropChain, dropSel) are delivered with 50k gas
    uint256 dropChain;
    bytes4 dropSel;
    uint256 dropLeft;
    uint256 dropped;

    bytes4 constant SEL_FUND = bytes4(keccak256("dividendFund(address,bytes32,bytes)"));
    bytes4 constant SEL_MINT = bytes4(keccak256("bridgeMint(address,bytes32,bytes32,address,uint256)"));
    bytes4 constant SEL_PAY = bytes4(keccak256("dividendPay(address,bytes32,uint256)"));

    function setUp() public override {
        super.setUp();
        vm.chainId(LASNA);
        wd = new KarryrWatchdog(address(reg), BASE, address(a.control), UNI, address(b.control));
        reg.setWatchdog(address(wd));
        chainOf[address(reg)] = LASNA;
        extraReactives.push(address(wd));
    }

    function _drop(uint256 chainId, bytes4 sel, uint256 n) internal {
        dropChain = chainId;
        dropSel = sel;
        dropLeft = n;
    }

    function _wdCron() internal {
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        r.topic1 = ++cronBlock;
        _reactTo(address(wd), r);
    }

    /// One network tick: Register cron, Watchdog cron (if subscribed), relay Lasna events, deliver callbacks.
    function _tick() internal {
        vm.recordLogs();
        _cron();
        if (wd.cronOn()) _wdCron();
        _relay(vm.getRecordedLogs());
        _relay(_deliver());
    }

    function _deliver() internal returns (Vm.Log[] memory logs) {
        vm.recordLogs();
        uint256 n = sys.cbCount();
        for (; cbDone < n; cbDone++) {
            ISystemContract.CallbackConfiguration_V_1_0 memory c = sys.cb(cbDone);
            bytes memory p = c.payload;
            assembly { mstore(add(p, 36), sload(reg.slot)) }
            vm.chainId(c.chainId);
            vm.prank(proxy);
            if (dropLeft > 0 && c.chainId == dropChain && bytes4(p) == dropSel) {
                dropLeft--;
                dropped++;
                (bool bad,) = c.recipient.call{gas: 50_000}(p); // starved: the command reverts, no Ack
                assertFalse(bad, "starved callback should fail");
                continue;
            }
            (bool ok,) = c.recipient.call{gas: c.gasLimit - PROXY_OVERHEAD}(p);
            assertTrue(ok, "callback failed");
        }
        logs = vm.getRecordedLogs();
    }

    function _declare() internal returns (uint256 id, uint256 rt, uint256 pt) {
        vm.chainId(BASE);
        rt = block.timestamp + 20;
        pt = rt + 120;
        vm.recordLogs();
        id = issuer.declareDividend(APS, rt, pt);
        _relay(vm.getRecordedLogs());
    }

    function _state(uint256 id) internal view returns (uint8 st) {
        (st,,,,,,,,,) = reg.divs(id);
    }

    function _countFunded(Vm.Log[] memory logs) internal view returns (uint256 n) {
        bytes32 t = keccak256("Funded(uint256,uint256,uint64,uint256)");
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(a.payout) && logs[i].topics[0] == t) n++;
        }
    }

    // ------------------------------------------------------------------ matrix 7

    function test_m7_failedFundCallback_resent_noDoubleFunding() public {
        _issue(alice, 100e18);
        _issue(carol, 60e18);
        (uint256 id, uint256 rt,) = _declare();
        _drop(BASE, SEL_FUND, 1);
        vm.warp(rt + 60);
        _tick(); // cut: Base fund starved, Unichain acked
        assertEq(dropped, 1);
        assertEq(_state(id), reg.FUNDING(), "one Ack missing");
        assertEq(wd.pendingCount(), 2);
        assertTrue(wd.cronOn());
        bytes32 cmdA = reg.fundCommandId(id, BASE);
        assertFalse(a.control.executed(cmdA));

        vm.warp(block.timestamp + wd.ACK_TIMEOUT() - 1);
        _tick();
        (, uint8 att,,,) = wd.cmds(cmdA);
        assertEq(att, 1, "no resend before the timeout");

        vm.warp(block.timestamp + 1);
        uint256 n0 = sys.cbCount();
        _tick(); // watchdog resends with 1.5x gas
        assertEq(sys.cb(n0).gasLimit, reg.FUND_GAS() * 3 / 2, "gas stepped");
        assertEq(_state(id), reg.OPEN(), "opened after resend");
        assertEq(a.payout.entitlement(id, alice), 50e6);
        assertEq(a.payout.entitlement(id, carol), 30e6);
        assertEq(a.payout.earmarked(), 80e6);

        // the original command delivered late (network retry) and a third copy: no double funding
        vm.chainId(BASE);
        bytes memory again = sys.cb(n0).payload;
        assembly { mstore(add(again, 36), sload(reg.slot)) }
        vm.recordLogs();
        vm.prank(proxy);
        (bool ok,) = address(a.control).call(again);
        assertTrue(ok);
        assertEq(_countFunded(vm.getRecordedLogs()), 0, "Funded once only");
        assertEq(a.payout.earmarked(), 80e6, "earmark unchanged");
        assertEq(a.payout.entitlement(id, alice), 50e6, "entitlement unchanged");

        _tick();
        assertEq(wd.pendingCount(), 0);
        assertFalse(wd.cronOn(), "watchdog cron off when nothing is pending");
    }

    function test_gasStepping_thenStuck_actionStaysClosed() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt,) = _declare();
        _drop(BASE, SEL_FUND, 3);
        vm.warp(rt + 60);
        _tick();
        bytes32 cmd = reg.fundCommandId(id, BASE);
        uint64[] memory seen = new uint64[](3);
        seen[0] = reg.FUND_GAS();
        for (uint256 k = 1; k <= 2; k++) {
            vm.warp(block.timestamp + wd.ACK_TIMEOUT());
            uint256 n0 = sys.cbCount();
            _tick();
            seen[k] = sys.cb(n0).gasLimit;
        }
        assertEq(seen[1], reg.FUND_GAS() * 3 / 2);
        assertEq(seen[2], reg.FUND_GAS() * 2);
        assertEq(dropped, 3);

        vm.recordLogs();
        vm.warp(block.timestamp + wd.ACK_TIMEOUT());
        uint256 n1 = sys.cbCount();
        _cron();
        _wdCron();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(sys.cbCount(), n1, "no fourth attempt");
        bool stuck;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(wd) && logs[i].topics[0] == keccak256("Stuck(bytes32)")) {
                assertEq(logs[i].topics[1], cmd);
                stuck = true;
            }
        }
        assertTrue(stuck, "Stuck emitted");
        assertEq(_state(id), reg.FUNDING(), "action never opens");
        assertEq(a.payout.earmarked(), 0);
        assertTrue(wd.closed(cmd));
    }

    function test_mintCallbackDropped_resent_mintedOnce() public {
        _issue(alice, 100e18);
        _drop(UNI, SEL_MINT, 1);
        _relay(_bridgeAtoB(alice, 40e18, bob));
        vm.warp(block.timestamp + DELAY);
        _tick();
        assertEq(b.stock.rawBalanceOf(bob), 0, "first mint starved");
        vm.warp(block.timestamp + wd.ACK_TIMEOUT());
        _tick();
        assertEq(b.stock.rawBalanceOf(bob), 40e18, "minted by the resend");
        assertEq(reg.inTransit(), 0);
        _tick();
        assertEq(wd.pendingCount(), 0);
        // the register refuses to resend a confirmed mint
        vm.chainId(LASNA);
        bytes32 tid = reg.queue(0);
        vm.prank(address(wd));
        assertFalse(reg.resend(1, tid, UNI, 900_000));
    }

    function test_payCommandDropped_resent_paidOnce() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt, uint256 pt) = _declare();
        vm.warp(rt + 60);
        _tick();
        assertEq(_state(id), reg.OPEN());
        _drop(BASE, SEL_PAY, 1);
        vm.warp(pt + 60);
        _tick();
        assertEq(a.cash.balanceOf(alice), 0, "pay starved");
        vm.warp(block.timestamp + wd.ACK_TIMEOUT());
        uint256 n0 = sys.cbCount();
        _tick();
        assertEq(sys.cb(n0).gasLimit, 10_000_000, "1.5 x PAY_GAS capped at 10M");
        assertEq(a.cash.balanceOf(alice), 50e6);
        assertEq(_state(id), reg.CLOSED());
    }

    function test_ackMissedByWatchdog_confirmedFromRegister_noResend() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt,) = _declare();
        vm.warp(rt + 60);
        // cut + deliver, but the Acks reach only the Register (the watchdog misses them)
        vm.recordLogs();
        _cron();
        _relay(vm.getRecordedLogs());
        address w = extraReactives[0];
        extraReactives.pop();
        _relay(_deliver());
        extraReactives.push(w);
        assertEq(_state(id), reg.OPEN());
        assertEq(wd.pendingCount(), 2);
        vm.warp(block.timestamp + wd.ACK_TIMEOUT());
        uint256 n0 = sys.cbCount();
        _tick();
        assertEq(sys.cbCount(), n0, "no resend of an acked command");
        assertEq(wd.pendingCount(), 0);
    }

    function test_ackBeforeRequestEvent_notTracked() public {
        bytes32 cmd = keccak256("x");
        IReactive.LogRecord memory ack;
        ack.chainId = BASE;
        ack.contractAddress = address(a.control);
        ack.topic0 = uint256(keccak256("Ack(bytes32,uint256)"));
        ack.topic1 = uint256(cmd);
        ack.topic2 = BASE;
        _reactTo(address(wd), ack);
        IReactive.LogRecord memory req;
        req.chainId = LASNA;
        req.contractAddress = address(reg);
        req.topic0 = uint256(keccak256("PayRequested(uint256,bytes32,uint256)"));
        req.topic1 = 1;
        req.topic2 = uint256(cmd);
        req.data = abi.encode(BASE);
        _reactTo(address(wd), req);
        assertEq(wd.pendingCount(), 0);
        assertFalse(wd.cronOn());
    }

    function test_onlyWatchdogResends_onlySystemReacts() public {
        vm.expectRevert(KarryrRegister.NotWatchdog.selector);
        reg.resend(2, bytes32(uint256(1)), BASE, 1);
        vm.expectRevert(KarryrRegister.AlreadySet.selector);
        reg.setWatchdog(address(1));
        IReactive.LogRecord memory r;
        vm.expectRevert();
        wd.react(r);
    }

    function test_atMostEightPerTick() public {
        _issue(alice, 1000e18);
        // 12 bridges, all mints starved on first delivery
        _drop(UNI, SEL_MINT, 12);
        for (uint256 i; i < 12; i++) {
            _relay(_bridgeAtoB(alice, 1e18, address(uint160(0x5000 + i))));
        }
        vm.warp(block.timestamp + DELAY);
        _tick(); // register sends 6 (its MAX_PER_TICK)
        _tick(); // and the other 6
        assertEq(wd.pendingCount(), 12);
        vm.warp(block.timestamp + wd.ACK_TIMEOUT());
        vm.recordLogs();
        _cron();
        _wdCron();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 resends;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(wd) && logs[i].topics[0] == keccak256("Resend(bytes32,uint8,uint64)")) resends++;
        }
        assertEq(resends, 8, "at most 8 commands per tick");
    }

    // ------------------------------------------------------------------ gas

    function test_gas_watchdogFundResendUnderBudget() public {
        _issue(alice, 1000e18);
        for (uint256 i; i < 9; i++) {
            address u = address(uint160(0x2000 + i));
            vm.chainId(BASE);
            vm.recordLogs();
            vm.prank(alice);
            a.stock.transferRaw(u, 2e18);
            _relay(vm.getRecordedLogs());
            vm.chainId(BASE);
            vm.recordLogs();
            vm.startPrank(u);
            a.stock.approve(address(a.lending), type(uint256).max);
            a.lending.deposit(1e18);
            vm.stopPrank();
            _relay(vm.getRecordedLogs());
        }
        vm.chainId(BASE);
        vm.recordLogs();
        vm.startPrank(alice);
        a.stock.approve(address(a.lending), type(uint256).max);
        a.lending.deposit(1e18);
        vm.stopPrank();
        _relay(vm.getRecordedLogs()); // 20 entries on Base
        (uint256 id, uint256 rt,) = _declare();
        _drop(BASE, SEL_FUND, 1);
        _drop(UNI, SEL_FUND, 0);
        _drop(BASE, SEL_FUND, 1);
        vm.warp(rt + 60);
        _tick();
        assertEq(_state(id), reg.FUNDING());
        vm.warp(block.timestamp + wd.ACK_TIMEOUT());
        sys.setLight(true);
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        vm.chainId(LASNA);
        vm.prank(SYS);
        uint256 g = gasleft();
        wd.react(r);
        uint256 used = g - gasleft();
        uint256 budget = used + 60_000; // + one live callback-request bound (Phase 0 probe)
        emit log_named_uint("watchdog fund-resend react estimate (20 entries)", budget);
        assertLt(budget, 700_000);
        assertEq(sys.lightCount(), 1, "one fund resend");
    }
}
