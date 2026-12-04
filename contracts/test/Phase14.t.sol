// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {WatchHarness} from "./WatchHarness.sol";

/// Payment tracking from the cumulative SettlementBalance event (observed live on kMSFT: the Register missed every
/// Unichain Paid event and the dividend never closed). Lost events are simulated by not relaying them.
contract Phase14Test is WatchHarness {
    function _openDividend() internal returns (uint256 aid, uint256 pt) {
        _issue(alice, 100e18);
        _relay(_bridgeAtoB(alice, 40e18, bob));
        _deliverCallbacks();
        vm.warp(block.timestamp + DELAY + 60);
        _tick();
        vm.chainId(BASE);
        uint256 rt = block.timestamp + 20;
        pt = rt + 120;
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

    function _state(uint256 aid) internal view returns (uint8 st, uint256 paid) {
        (st,,,,,,,,, paid) = reg.divs(aid);
    }

    function test_lostUnichainPayments_syncPaidCloses() public {
        (uint256 aid,) = _openDividend();
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(alice);
        a.payout.claim(aid);
        _relay(vm.getRecordedLogs());
        vm.chainId(UNI);
        vm.prank(bob);
        b.payout.claim(aid); // logs lost
        (uint8 st, uint256 paid) = _state(aid);
        assertEq(st, 4, "stuck PAYING without Unichain's events");
        assertEq(paid, 30e6);

        vm.recordLogs();
        b.payout.syncPaid(aid); // anyone
        _relay(vm.getRecordedLogs());
        (st, paid) = _state(aid);
        assertEq(paid, 50e6, "Unichain total recovered");
        assertEq(st, reg.CLOSED(), "closed");
    }

    function test_syncAndDuplicateEvents_doNotDoubleCount() public {
        (uint256 aid,) = _openDividend();
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(alice);
        a.payout.claim(aid);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        _relay(logs);
        _relayDup(logs);
        vm.recordLogs();
        a.payout.syncPaid(aid);
        a.payout.syncPaid(aid);
        _relay(vm.getRecordedLogs());
        (uint8 st, uint256 paid) = _state(aid);
        assertEq(paid, 30e6, "cumulative, counted once");
        assertEq(st, 4);
    }
}
