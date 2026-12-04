// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {WatchHarness} from "./WatchHarness.sol";
import {KarryrBridge} from "../src/shared/KarryrBridge.sol";

/// Recovery from events Reactive dropped (observed live: events are not replayed after a reactive contract's debt is
/// paid). Lost events are simulated by not relaying them; recovery uses the permissionless replay / sync functions.
contract Phase11Test is WatchHarness {
    address carol = makeAddr("carol");

    function _ledgerOk() internal view returns (bool) {
        int256 sA = reg.supply(BASE);
        int256 sB = reg.supply(UNI);
        return sA + sB + reg.inTransit() == reg.totalIssued() && sA == int256(a.stock.rawTotalSupply())
            && sB == int256(b.stock.rawTotalSupply());
    }

    function _lostBurn(address from, uint256 raw, address to) internal returns (bytes32 id) {
        vm.chainId(BASE);
        vm.prank(from);
        id = a.bridge.bridge(raw, UNI, to); // emitted, never relayed: the Register misses it
    }

    function _relayed(function () internal f) internal {
        vm.recordLogs();
        f();
        _relay(vm.getRecordedLogs());
    }

    function _replayBurn(bytes32 id) internal {
        vm.chainId(BASE);
        vm.recordLogs();
        a.bridge.replayBurn(id);
        _relay(vm.getRecordedLogs());
    }

    function _syncSupply(bool onBase) internal {
        vm.chainId(onBase ? BASE : UNI);
        vm.recordLogs();
        (onBase ? a.stock : b.stock).syncSupply();
        _relay(vm.getRecordedLogs());
    }

    function _syncHolder(bool onBase, address h) internal {
        vm.chainId(onBase ? BASE : UNI);
        vm.recordLogs();
        (onBase ? a.stock : b.stock).syncHolder(h);
        _relay(vm.getRecordedLogs());
    }

    // ------------------------------------------------------------------ the live failure, reproduced and recovered

    function test_missedBurn_replayed_mintsAndLedgerRecovers() public {
        _issue(alice, 100e18);
        bytes32 id = _lostBurn(alice, 10e18, bob);
        assertEq(reg.supply(BASE), 100e18, "mirror missed the burn");
        assertEq(int256(a.stock.rawTotalSupply()), 90e18);
        vm.warp(block.timestamp + DELAY + 60);
        _tick();
        assertEq(b.stock.rawBalanceOf(bob), 0, "never minted: the Register never queued it");

        vm.warp(block.timestamp + 1);
        _replayBurn(id); // anyone can call it
        assertEq(reg.supply(BASE), 90e18);
        assertEq(reg.inTransit(), 10e18);
        _tick(); // delay already elapsed since the original burn time
        assertEq(b.stock.rawBalanceOf(bob), 10e18, "minted after the replay");
        assertEq(reg.inTransit(), 0);
        // the burn's RawTransfer was lost too: alice's mirror balance is still 100
        _syncHolder(true, alice);
        assertTrue(_ledgerOk());
    }

    function test_replayOfSeenBurn_isNoOp() public {
        _issue(alice, 100e18);
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(alice);
        bytes32 id = a.bridge.bridge(10e18, UNI, bob);
        _relay(vm.getRecordedLogs());
        int256 s = reg.supply(BASE);
        int256 t = reg.inTransit();
        _replayBurn(id);
        _replayBurn(id);
        assertEq(reg.supply(BASE), s);
        assertEq(reg.inTransit(), t);
    }

    function test_missedMint_replayed() public {
        _issue(alice, 100e18);
        _relay(_bridgeAtoB(alice, 10e18, bob));
        vm.warp(block.timestamp + DELAY);
        _cron();
        _deliverCallbacks(); // mint happens on Unichain, its logs are lost
        assertEq(b.stock.rawBalanceOf(bob), 10e18);
        assertEq(reg.inTransit(), 10e18, "mirror still thinks it is in transit");
        bytes32 id = reg.queue(0);
        vm.chainId(UNI);
        vm.recordLogs();
        b.bridge.replayMint(id);
        _relay(vm.getRecordedLogs());
        assertEq(reg.inTransit(), 0);
        assertEq(reg.supply(UNI), 10e18);
        _syncHolder(false, bob); // the mint's RawTransfer was lost too
        assertTrue(_ledgerOk());
    }

    // ------------------------------------------------------------------ order independence of sync vs replay

    function test_supplySyncBeforeBurnReplay_noDoubleCount() public {
        _issue(alice, 100e18);
        bytes32 id = _lostBurn(alice, 10e18, bob);
        vm.warp(block.timestamp + 5);
        _syncSupply(true); // adopts 90 first
        assertEq(reg.supply(BASE), 90e18);
        _replayBurn(id); // burn time is before the sync: supply not touched again
        assertEq(reg.supply(BASE), 90e18, "not double counted");
        assertEq(reg.inTransit(), 10e18);
        vm.warp(block.timestamp + DELAY + 60);
        _tick();
        assertEq(b.stock.rawBalanceOf(bob), 10e18);
        _syncHolder(true, alice);
        assertTrue(_ledgerOk());
    }

    function test_holderSync_recoversMissedTransfers_laterDeltasStillApply() public {
        _issue(alice, 100e18);
        vm.chainId(BASE);
        vm.prank(alice);
        a.stock.transferRaw(carol, 30e18); // lost
        assertEq(reg.holderAt(0, BASE, carol), 0);
        vm.warp(block.timestamp + 1);
        _syncHolder(true, alice);
        _syncHolder(true, carol);
        assertEq(reg.holderAt(0, BASE, alice), 70e18);
        assertEq(reg.holderAt(0, BASE, carol), 30e18);
        vm.warp(block.timestamp + 1);
        vm.recordLogs();
        vm.prank(carol);
        a.stock.transferRaw(alice, 5e18); // seen, after the sync: applied
        _relay(vm.getRecordedLogs());
        assertEq(reg.holderAt(0, BASE, alice), 75e18);
        assertEq(reg.holderAt(0, BASE, carol), 25e18);
    }

    function test_missedIssue_supplySync_invariantShowsIt() public {
        _issue(alice, 100e18);
        vm.chainId(BASE);
        a.stock.issue(carol, 50e18); // Issued + RawTransfer lost
        vm.warp(block.timestamp + 1);
        _syncSupply(true);
        _syncHolder(true, carol);
        // supply and holders now match the chain, but totalIssued never saw the issue: KARRYR Proof flags it
        assertEq(reg.supply(BASE), 150e18);
        assertFalse(reg.invariantHolds(), "a missed issuance cannot be hidden by a sync");
    }

    // ------------------------------------------------------------------ a dividend after recovery is correct

    function test_dividendAfterRecovery_opensAndPaysRight() public {
        _issue(alice, 100e18);
        bytes32 id = _lostBurn(alice, 40e18, bob);
        vm.warp(block.timestamp + 1);
        _replayBurn(id);
        _syncHolder(true, alice);
        vm.warp(block.timestamp + DELAY + 60);
        _tick();
        vm.chainId(BASE);
        uint256 rt = block.timestamp + 20;
        vm.recordLogs();
        uint256 aid = issuer.declareDividend(500_000, rt, rt + 120);
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _tick();
        _tick();
        (uint8 st,,,,,,,,,) = reg.divs(aid);
        assertEq(st, reg.OPEN(), "Payouts re-verified the recovered snapshot and acked");
        assertEq(a.payout.entitlement(aid, alice), 30e6);
        assertEq(b.payout.entitlement(aid, bob), 20e6);
    }

    function test_withoutRecovery_dividendNeverOpens() public {
        _issue(alice, 100e18);
        _lostBurn(alice, 40e18, bob);
        vm.chainId(BASE);
        uint256 rt = block.timestamp + 20;
        vm.recordLogs();
        uint256 aid = issuer.declareDividend(500_000, rt, rt + 120);
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _cron();
        uint256 n = sys.cbCount();
        uint256 failed;
        for (uint256 i = cbDone; i < n; i++) {
            bytes memory p = sys.cb(i).payload;
            assembly { mstore(add(p, 36), sload(reg.slot)) }
            vm.chainId(sys.cb(i).chainId);
            vm.prank(proxy);
            (bool ok,) = sys.cb(i).recipient.call{gas: sys.cb(i).gasLimit - PROXY_OVERHEAD}(p);
            if (!ok) failed++;
        }
        cbDone = n;
        assertGt(failed, 0, "a Payout rejected the stale snapshot (SupplyMismatch)");
        (uint8 st,,,,,,,,,) = reg.divs(aid);
        assertTrue(st != reg.OPEN() && st != reg.CLOSED(), "a stale mirror is refused, not paid");
        assertEq(a.payout.entitlement(aid, alice), 0);
    }

    function test_replay_unknownReverts() public {
        vm.chainId(BASE);
        vm.expectRevert(KarryrBridge.UnknownTransfer.selector);
        a.bridge.replayBurn(bytes32(uint256(1)));
        vm.expectRevert(KarryrBridge.UnknownTransfer.selector);
        a.bridge.replayMint(bytes32(uint256(1)));
    }
}
