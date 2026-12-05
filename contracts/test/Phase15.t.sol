// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {WatchHarness} from "./WatchHarness.sol";
import {KarryrGuard} from "../src/reactive/KarryrGuard.sol";
import {KarryrGuardGate} from "../src/shared/KarryrGuardGate.sol";
import {KarryrDrillVault} from "../src/base/KarryrDrillVault.sol";
import {KarryrPayout, IGuardGate} from "../src/shared/KarryrPayout.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";
import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";

/// KARRYR Guard: a drain seen on one chain freezes dividend payouts on every chain; normal payments never alarm.
/// Every relayed batch is one transaction for the Guard (one tx hash, logs in order), as on the real network.
contract Phase15Test is WatchHarness {
    KarryrGuard guard;
    KarryrGuardGate gateA;
    KarryrGuardGate gateB;
    KarryrDrillVault drill;
    address attacker = makeAddr("attacker");
    uint256 guardBatch;

    function setUp() public override {
        super.setUp();
        vm.chainId(BASE);
        drill = new KarryrDrillVault(IERC20(address(a.cash)));
        a.cash.mint(address(drill), 5_000e6);
        address predicted = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 2);
        gateA = new KarryrGuardGate(proxy, predicted);
        vm.chainId(UNI);
        gateB = new KarryrGuardGate(proxy, predicted);
        vm.chainId(LASNA);
        guard = new KarryrGuard(
            KarryrGuard.Chain(BASE, address(a.cash), address(a.payout), address(gateA)),
            KarryrGuard.Chain(UNI, address(b.cash), address(b.payout), address(gateB)),
            address(drill)
        );
        assertEq(address(guard), predicted, "guard address prediction");
        a.payout.setGate(IGuardGate(address(gateA)));
        b.payout.setGate(IGuardGate(address(gateB)));
        chainOf[address(a.cash)] = BASE;
        chainOf[address(b.cash)] = UNI;
        chainOf[address(drill)] = BASE;
    }

    /// Relay to the Register / Watchdog as usual, and to the Guard with one tx hash per batch.
    function _relayAs(Vm.Log[] memory logs, uint256 batch) internal override {
        super._relayAs(logs, batch);
        uint256 h = uint256(keccak256(abi.encode("tx", ++guardBatch)));
        for (uint256 i; i < logs.length; i++) {
            uint256 cid = chainOf[logs[i].emitter];
            if (cid == 0) continue;
            IReactive.LogRecord memory r = _toRecord(logs[i], cid, i);
            r.txHash = h;
            if (_subscribedBy(address(guard), cid, logs[i].emitter, r.topic0) && _topic1Ok(cid, logs[i].emitter, r)) {
                _reactTo(address(guard), r);
            }
        }
    }

    /// The network filters on topic1 too: kUSD transfers reach the Guard only when `from` is a watched holder.
    function _topic1Ok(uint256 cid, address emitter, IReactive.LogRecord memory r) internal view returns (bool) {
        uint256 n = sys.subCount();
        for (uint256 i; i < n; i++) {
            if (sys.subBy(i) != address(guard)) continue;
            (uint256 sc, address sa, uint256 st0, uint256 st1,,) = sys.subs(i);
            if (sc == cid && sa == emitter && st0 == r.topic0 && (st1 == REACTIVE_IGNORE_ || st1 == r.topic1)) return true;
        }
        return false;
    }

    uint256 constant REACTIVE_IGNORE_ = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;

    /// Executes the Guard's pending callbacks (rvm id = the Guard).
    function _deliverGuard() internal returns (uint256 n) {
        uint256 total = sys.cbCount();
        for (; cbDone < total; cbDone++) {
            ISystemContract.CallbackConfiguration_V_1_0 memory c = sys.cb(cbDone);
            bytes memory p = c.payload;
            assertTrue(c.recipient == address(gateA) || c.recipient == address(gateB), "only gate callbacks pending");
            address g = address(guard);
            assembly { mstore(add(p, 36), g) }
            vm.chainId(c.chainId);
            vm.prank(proxy);
            (bool ok,) = c.recipient.call{gas: c.gasLimit - PROXY_OVERHEAD}(p);
            assertTrue(ok, "freeze callback failed");
            n++;
        }
    }

    function _openDividend() internal returns (uint256 aid) {
        _issue(alice, 100e18);
        _relay(_bridgeAtoB(alice, 40e18, bob));
        _deliverCallbacks();
        vm.warp(block.timestamp + DELAY + 60);
        _tick();
        vm.chainId(BASE);
        uint256 rt = block.timestamp + 20;
        uint256 pt = rt + 120;
        vm.recordLogs();
        aid = issuer.declareDividend(500_000, rt, pt);
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _tick();
        _tick();
        (uint8 st,,,,,,,,,) = reg.divs(aid);
        assertEq(st, reg.OPEN(), "open");
        vm.warp(pt + 1);
    }

    // ------------------------------------------------------------------ no false alarms

    function test_normalDividend_bothChains_noAlarm() public {
        uint256 aid = _openDividend();
        vm.warp(block.timestamp + 60); // payday margin
        _tick(); // pay-time commands: payAll on both chains
        (uint8 st,,,,,,,,, uint256 paid) = reg.divs(aid);
        assertEq(st, reg.CLOSED(), "paid and closed");
        assertEq(paid, 50e6);
        assertEq(guard.alarms(), 0, "no alarm for normal payments");
        assertEq(guard.paidTotal(BASE, aid), 30e6);
        assertEq(guard.paidTotal(UNI, aid), 20e6);
        assertEq(guard.funded(BASE, aid), 30e6);
        assertFalse(gateA.frozen());
        assertFalse(gateB.frozen());
    }

    function test_holderClaims_noAlarm() public {
        uint256 aid = _openDividend();
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(alice);
        a.payout.claim(aid);
        _relay(vm.getRecordedLogs());
        vm.chainId(UNI);
        vm.recordLogs();
        vm.prank(bob);
        b.payout.setPayTo(makeAddr("savings"));
        vm.prank(bob);
        b.payout.claim(aid);
        _relay(vm.getRecordedLogs());
        assertEq(guard.alarms(), 0);
    }

    // ------------------------------------------------------------------ drain on one chain freezes both

    function test_drainOnBase_freezesBothChains_moneyOnUnichainStays() public {
        uint256 aid = _openDividend();
        uint256 uniBefore = b.cash.balanceOf(address(b.payout));

        // exploit on Base: cash leaves the payout with no payment behind it
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(address(a.payout));
        a.cash.transfer(attacker, 100_000e6);
        _relay(vm.getRecordedLogs());
        assertEq(guard.alarms(), 1, "alarm");
        assertEq(_deliverGuard(), 2, "one freeze per chain");
        assertTrue(gateA.frozen(), "Base frozen");
        assertTrue(gateB.frozen(), "Unichain frozen");

        // nobody can take money out on either chain while frozen
        vm.chainId(UNI);
        vm.prank(bob);
        vm.expectRevert(KarryrPayout.Frozen.selector);
        b.payout.claim(aid);
        vm.chainId(BASE);
        vm.prank(alice);
        vm.expectRevert(KarryrPayout.Frozen.selector);
        a.payout.claim(aid);
        assertEq(b.cash.balanceOf(address(b.payout)), uniBefore, "Unichain money untouched");

        // the issuer reviews and releases; entitlements are intact
        vm.chainId(UNI);
        gateB.release();
        vm.prank(bob);
        b.payout.claim(aid);
        assertEq(b.cash.balanceOf(bob), 20e6, "bob paid after release");
    }

    function test_drillVaultExploit_freezesPayouts() public {
        _openDividend();
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(attacker);
        drill.exploit();
        _relay(vm.getRecordedLogs());
        assertEq(a.cash.balanceOf(attacker), 5_000e6, "drill drained");
        assertEq(guard.alarms(), 1);
        _deliverGuard();
        assertTrue(gateA.frozen() && gateB.frozen());
    }

    function test_repeatAlarmsSameTx_oneFreezeEach() public {
        _openDividend();
        vm.chainId(BASE);
        vm.recordLogs();
        vm.startPrank(address(a.payout));
        a.cash.transfer(attacker, 1e6);
        a.cash.transfer(attacker, 1e6);
        vm.stopPrank();
        _relay(vm.getRecordedLogs()); // one tx, two outflows
        assertEq(guard.alarms(), 2);
        assertEq(_deliverGuard(), 2, "freeze sent once per chain for the tx");
        assertEq(gateA.freezes(), 1);
    }

    // ------------------------------------------------------------------ rule 2: paid more than funded

    function test_overpayment_alarms() public {
        uint256 aid = 777;
        IReactive.LogRecord memory f;
        f.chainId = UNI;
        f.contractAddress = address(b.payout);
        f.topic0 = uint256(keccak256("Funded(uint256,uint256,uint64,uint256)"));
        f.topic1 = aid;
        f.data = abi.encode(uint256(10e6), uint64(1), uint256(1e18));
        f.txHash = 1;
        _reactTo(address(guard), f);
        IReactive.LogRecord memory p;
        p.chainId = UNI;
        p.contractAddress = address(b.payout);
        p.topic0 = uint256(keccak256("Paid(uint256,address,uint256,uint256)"));
        p.topic1 = aid;
        p.topic2 = uint256(uint160(bob));
        p.data = abi.encode(uint256(15e6), block.timestamp);
        p.txHash = 2;
        _reactTo(address(guard), p);
        assertEq(guard.alarms(), 1, "paid 15 of 10 funded");
    }

    // ------------------------------------------------------------------ access

    function test_onlyGuardFreezes_onlyOwnerReleases() public {
        vm.chainId(BASE);
        vm.prank(proxy);
        vm.expectRevert(abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, address(reg), address(guard)));
        gateA.freeze(address(reg), BASE, address(a.payout), 1, 1, 1);
        vm.prank(attacker);
        vm.expectRevert();
        gateA.freeze(address(guard), BASE, address(a.payout), 1, 1, 1); // not through the proxy
        vm.prank(attacker);
        vm.expectRevert(KarryrGuardGate.NotOwner.selector);
        gateA.release();
        vm.prank(attacker);
        vm.expectRevert(KarryrPayout.NotOwner.selector);
        a.payout.setGate(IGuardGate(attacker));
        vm.expectRevert(KarryrPayout.AlreadySet.selector);
        a.payout.setGate(IGuardGate(attacker));
    }
}
