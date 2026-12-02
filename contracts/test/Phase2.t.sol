// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {Harness} from "./Harness.sol";
import {KarryrRegister} from "../src/reactive/KarryrRegister.sol";
import {KarryrPayout} from "../src/shared/KarryrPayout.sol";
import {KarryrIssuer} from "../src/base/KarryrIssuer.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";

/// Record Date engine + KARRYR Proof. Matrix cases 1-6 from the build brief, plus payout guarantees.
contract Phase2Test is Harness {
    uint256 constant APS = 500_000; // 0.5 kUSD (6 dp) per 1e18 share
    address carol = makeAddr("carol");
    address dami = makeAddr("dami");

    // ------------------------------------------------------------------ helpers

    function _declare(uint256 rtIn, uint256 ptIn) internal returns (uint256 id, uint256 rt) {
        vm.chainId(BASE);
        rt = block.timestamp + rtIn;
        vm.recordLogs();
        id = issuer.declareDividend(APS, rt, rt + ptIn);
        _relay(vm.getRecordedLogs());
    }

    function _xfer(Side memory s, uint256 cid, address from, address to, uint256 raw) internal {
        vm.chainId(cid);
        vm.recordLogs();
        vm.prank(from);
        s.stock.transferRaw(to, raw);
        _relay(vm.getRecordedLogs());
    }

    /// cron tick + execute any callbacks it requested + relay their logs (mints, acks)
    function _tick() internal {
        _cron();
        _relay(_deliverCallbacks());
    }

    function _pay(Side memory s, uint256 cid, uint256 id, address who) internal {
        vm.chainId(cid);
        address[] memory w = new address[](1);
        w[0] = who;
        vm.recordLogs();
        s.payout.pushPay(id, w);
        _relay(vm.getRecordedLogs());
    }

    function _state(uint256 id) internal view returns (uint8 st) {
        (st,,,,,,,,,) = reg.divs(id);
    }

    function _ent(Side memory s, uint256 id, address who) internal view returns (uint256) {
        return s.payout.entitlement(id, who);
    }

    // ------------------------------------------------------------------ issuer

    function test_issuer_ownerOnlyAndTimes() public {
        vm.prank(alice);
        vm.expectRevert(KarryrIssuer.NotOwner.selector);
        issuer.declareDividend(APS, block.timestamp + 10, block.timestamp + 20);
        vm.expectRevert(KarryrIssuer.BadTimes.selector);
        issuer.declareDividend(APS, block.timestamp, block.timestamp + 20);
    }

    // ------------------------------------------------------------------ matrix 1: finished before record time

    function test_m1_transferFinishedBeforeRecordTime_entitlementOnDestination() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt) = _declare(100, 60);
        assertEq(_state(id), reg.ARMED());
        assertTrue(reg.cronOn());

        _relay(_bridgeAtoB(alice, 40e18, bob));
        vm.warp(block.timestamp + DELAY);
        _tick(); // mint lands well before rt
        vm.warp(rt + 60);
        _tick(); // cut + fund + acks

        assertEq(_state(id), reg.OPEN());
        assertEq(_ent(a, id, alice), 30e6);
        assertEq(_ent(b, id, bob), 20e6);
        assertEq(_ent(a, id, bob), 0);
        assertTrue(reg.cronOn(), "cron stays on until the pay-time command");
        assertEq(reg.payPendingCount(), 1);
    }

    // ------------------------------------------------------------------ matrix 2: spans the record time

    function test_m2_transferSpansRecordTime_paidOnceOnDestinationToRecipient() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt) = _declare(20, 60);
        _relay(_bridgeAtoB(alice, 40e18, bob)); // burned before rt
        vm.warp(rt + 10); // burn + 30 → mint requested and delivered AFTER rt
        _tick();
        assertEq(b.stock.rawBalanceOf(bob), 40e18, "minted after rt");
        assertEq(reg.holderAt(id, UNI, bob), 0, "bob's record-time balance on Uni is 0");

        vm.warp(rt + 60);
        _tick();
        assertEq(_state(id), reg.OPEN());
        assertEq(_ent(a, id, alice), 30e6, "alice: 60 left on Base");
        assertEq(_ent(b, id, bob), 20e6, "bob credited for in-transit 40 on Uni");
        assertEq(_ent(a, id, bob), 0);

        // Paid exactly once.
        vm.warp(rt + 60);
        _pay(b, UNI, id, bob);
        _pay(b, UNI, id, bob);
        assertEq(b.cash.balanceOf(bob), 20e6);
        _pay(a, BASE, id, alice);
        assertEq(a.cash.balanceOf(alice), 30e6);
        assertEq(_state(id), reg.CLOSED());
    }

    function test_m2_inTransitAtCut_notYetMinted() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt) = _declare(50, 60);
        vm.warp(rt - 1);
        _relay(_bridgeAtoB(alice, 40e18, bob)); // burn at rt-1, mint due rt+29: still in flight at...
        vm.warp(rt + 60); // ...the cut tick: this same tick requests the mint AND cuts
        _cron();
        // The cut ran with the transfer still unminted on the Register's view.
        (,,,,, int256 total, int256 allocated,, int256 residual,) = reg.divs(id);
        assertEq(total, 50e6);
        assertEq(allocated, 50e6);
        assertEq(residual, 0);
        _relay(_deliverCallbacks());
        assertEq(_ent(b, id, bob), 20e6);
        assertEq(_ent(a, id, alice), 30e6);
    }

    // ------------------------------------------------------------------ matrix 3: burned after the record time

    function test_m3_transferBurnedAfterRecordTime_entitlementStaysWithSenderOnSource() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt) = _declare(10, 60);
        vm.warp(rt + 5);
        _relay(_bridgeAtoB(alice, 40e18, bob)); // burn after rt
        vm.warp(rt + 35);
        _tick(); // mint lands, after rt
        vm.warp(rt + 60);
        _tick();
        assertEq(_ent(a, id, alice), 50e6, "alice held 100 on Base at rt");
        assertEq(_ent(b, id, bob), 0);
    }

    // ------------------------------------------------------------------ matrix 4: duplicate delivery

    function test_m4_duplicateLogsIdenticalState() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt) = _declare(20, 60);
        Vm.Log[] memory burn = _bridgeAtoB(alice, 40e18, bob);
        _relay(burn);
        _relayDup(burn);
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(alice);
        a.stock.transferRaw(carol, 10e18);
        Vm.Log[] memory t = vm.getRecordedLogs();
        _relay(t);
        _relayDup(t);
        vm.warp(rt + 10);
        _cron();
        Vm.Log[] memory mint = _deliverCallbacks();
        _relay(mint);
        _relayDup(mint);
        vm.warp(rt + 60);
        _tick();
        _cron(); // a second tick must not re-cut
        assertEq(_ent(a, id, alice), 25e6);
        assertEq(_ent(a, id, carol), 5e6);
        assertEq(_ent(b, id, bob), 20e6);
        (,,,,, int256 total, int256 allocated,,,) = reg.divs(id);
        assertEq(total, 50e6);
        assertEq(allocated, 50e6);
    }

    // ------------------------------------------------------------------ matrix 5: out of order across chains

    function test_m5_outOfOrderAcrossChainsIdenticalAccounting() public {
        // Seed both chains with holders.
        _issue(alice, 100e18);
        _relay(_bridgeAtoB(alice, 40e18, bob));
        vm.warp(block.timestamp + DELAY);
        _tick();
        (uint256 id, uint256 rt) = _declare(30, 60);

        // Two pre-rt moves on different chains, captured, then relayed in both orders.
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(alice);
        a.stock.transferRaw(carol, 7e18);
        Vm.Log[] memory onBase = vm.getRecordedLogs();
        vm.chainId(UNI);
        vm.recordLogs();
        vm.prank(bob);
        b.stock.transferRaw(dami, 9e18);
        Vm.Log[] memory onUni = vm.getRecordedLogs();

        uint256 snap = vm.snapshotState();
        _relay(onBase);
        _relay(onUni);
        vm.warp(rt + 60);
        _tick();
        uint256[4] memory first =
            [_ent(a, id, alice), _ent(a, id, carol), _ent(b, id, bob), _ent(b, id, dami)];

        vm.revertToState(snap);
        _relay(onUni);
        _relay(onBase);
        vm.warp(rt + 60);
        _tick();
        uint256[4] memory second =
            [_ent(a, id, alice), _ent(a, id, carol), _ent(b, id, bob), _ent(b, id, dami)];

        for (uint256 i; i < 4; i++) {
            assertEq(first[i], second[i]);
        }
        assertEq(first[0], 26.5e6);
        assertEq(first[1], 3.5e6);
        assertEq(first[2], 15.5e6);
        assertEq(first[3], 4.5e6);
    }

    // ------------------------------------------------------------------ matrix 6: missing event

    /// A missed holder-to-holder transfer leaves the Register self-consistent (supply = holder sum), so Lasna
    /// cannot see it. The destination re-verifies against its own checkpoints: the fund reverts, no Ack,
    /// the action never opens and nobody is paid from the wrong snapshot.
    function test_m6_missingEventKeepsSettlementClosed() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt) = _declare(20, 60);
        vm.chainId(BASE);
        vm.prank(alice);
        a.stock.transferRaw(carol, 10e18); // NOT relayed
        vm.warp(rt + 60);
        _cron();
        assertEq(_state(id), reg.FUNDING());
        uint256 n = sys.cbCount();
        bool baseFailed;
        vm.recordLogs();
        for (; cbDone < n; cbDone++) {
            (uint256 cid, address to,, bytes memory p) = _cbParts(cbDone);
            assembly { mstore(add(p, 36), sload(reg.slot)) }
            vm.chainId(cid);
            vm.prank(proxy);
            (bool ok,) = to.call(p);
            if (cid == BASE) baseFailed = !ok;
        }
        _relay(vm.getRecordedLogs());
        assertTrue(baseFailed, "Base payout rejects the snapshot");
        assertEq(_state(id), reg.FUNDING(), "never opens");
        (,,,,,, bool open) = a.payout.actions(id);
        assertFalse(open);
        assertEq(_ent(a, id, alice), 0);
        assertEq(a.payout.earmarked(), 0);
    }

    /// Supply-level gap visible on Lasna: Invariant(holds=false) emitted, FAILED, no fund commands.
    function test_m6_holderMirrorMismatchWithSupplyFails() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt) = _declare(20, 60);
        // Relay only the Issued log of a new issuance, not its RawTransfer: supply 110, holder sum 100.
        vm.chainId(BASE);
        vm.recordLogs();
        a.stock.issue(dami, 10e18);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 issued = keccak256("Issued(address,uint256,uint256)");
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics[0] == issued) _react(_toRecord(logs[i], BASE, i));
        }
        vm.warp(rt + 60);
        uint256 cbBefore = sys.cbCount();
        vm.recordLogs();
        _cron();
        Vm.Log[] memory out = vm.getRecordedLogs();
        assertEq(_state(id), reg.FAILED());
        assertEq(sys.cbCount(), cbBefore, "no fund callbacks");
        bool sawFailedInvariant;
        bytes32 t = keccak256("Invariant(uint256,int256,int256,int256,int256,bool)");
        for (uint256 i; i < out.length; i++) {
            if (out[i].topics[0] == t && uint256(out[i].topics[1]) == id) {
                (,,,, bool holds) = abi.decode(out[i].data, (int256, int256, int256, int256, bool));
                sawFailedInvariant = !holds;
            }
        }
        assertTrue(sawFailedInvariant, "Invariant(holds=false) emitted");
    }

    // ------------------------------------------------------------------ proof: DividendBalance with rounding

    function test_dividendBalance_roundingResidualAccounted() public {
        // 3 holders with amounts that do not divide evenly.
        _issue(alice, 1e18 + 1);
        _issue(carol, 1e18 + 1);
        _issue(dami, 1e18 + 1);
        vm.chainId(BASE);
        vm.recordLogs();
        uint256 rt = block.timestamp + 20;
        uint256 id = issuer.declareDividend(333_333, rt, rt + 60);
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _tick();
        (,,,,, int256 total, int256 allocated, int256 withheld, int256 residual,) = reg.divs(id);
        assertEq(total, allocated + withheld + residual, "total = allocated + withheld + residual");
        assertGe(residual, 0);
        assertLe(residual, 3);
        assertEq(_state(id), reg.OPEN());
    }

    // ------------------------------------------------------------------ state machine + payout guarantees

    function test_secondDividendWhileArmedRejected() public {
        _issue(alice, 100e18);
        (uint256 id1,) = _declare(100, 60);
        (uint256 id2,) = _declare(200, 60);
        assertEq(_state(id1), reg.ARMED());
        assertEq(_state(id2), reg.NONE());
    }

    function test_claimAfterSellingKeepsEntitlement() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt) = _declare(20, 60);
        vm.warp(rt + 1);
        _xfer(a, BASE, alice, carol, 100e18); // sells everything after rt
        vm.warp(rt + 60);
        _tick();
        assertEq(_ent(a, id, alice), 50e6);
        assertEq(_ent(a, id, carol), 0);
        vm.chainId(BASE);
        vm.prank(alice);
        a.payout.claim(id);
        assertEq(a.cash.balanceOf(alice), 50e6);
    }

    function test_payout_tooEarlyAndOnlyControl() public {
        _issue(alice, 100e18);
        (uint256 id, uint256 rt) = _declare(20, 600);
        vm.warp(rt + 60);
        _tick();
        vm.chainId(BASE);
        vm.prank(alice);
        vm.expectRevert(KarryrPayout.TooEarly.selector);
        a.payout.claim(id);
        vm.expectRevert(KarryrPayout.NotControl.selector);
        a.payout.fundAndSet(address(0), "");
    }

    function test_payout_insufficientReserveNoAck() public {
        // Drain the Unichain reserve so its fund command reverts: no Ack, action stays FUNDING.
        vm.chainId(UNI);
        vm.prank(address(b.payout));
        b.cash.transfer(address(0xdead), RESERVE);
        _issue(alice, 100e18);
        _relay(_bridgeAtoB(alice, 40e18, bob));
        vm.warp(block.timestamp + DELAY);
        _tick();
        (uint256 id, uint256 rt) = _declare(20, 60);
        vm.warp(rt + 60);
        _cron();
        uint256 n = sys.cbCount();
        // Execute the Base fund normally, the Uni one must fail.
        bool sawFail;
        vm.recordLogs();
        for (; cbDone < n; cbDone++) {
            (uint256 cid, address to,, bytes memory p) = _cbParts(cbDone);
            assembly { mstore(add(p, 36), sload(reg.slot)) }
            vm.chainId(cid);
            vm.prank(proxy);
            (bool ok,) = to.call(p);
            if (cid == UNI) sawFail = !ok;
        }
        _relay(vm.getRecordedLogs());
        assertTrue(sawFail);
        assertEq(_state(id), reg.FUNDING(), "waits for both acks");
        assertEq(b.payout.earmarked(), 0);
    }

    function _cbParts(uint256 i) internal view returns (uint256, address, uint64, bytes memory) {
        (uint256 cid, address to, uint64 g, bytes memory p) = _cbTuple(i);
        return (cid, to, g, p);
    }

    function _cbTuple(uint256 i) internal view returns (uint256 cid, address to, uint64 g, bytes memory p) {
        cid = sys.cb(i).chainId;
        to = sys.cb(i).recipient;
        g = sys.cb(i).gasLimit;
        p = sys.cb(i).payload;
    }

    // ------------------------------------------------------------------ gas

    uint256 constant LIVE_CB_BOUND = 60_000;

    function test_gas_cutWithFullHolderSetUnderBudget() public {
        _issue(alice, 1000e18);
        // 16 holders on Base (cap), plus a few on Uni.
        for (uint256 i; i < 15; i++) {
            _xfer(a, BASE, alice, address(uint160(0x1000 + i)), 1e18);
        }
        _relay(_bridgeAtoB(alice, 10e18, bob));
        vm.warp(block.timestamp + DELAY);
        _tick();
        (uint256 id, uint256 rt) = _declare(20, 60);
        vm.warp(rt + 60);
        sys.setLight(true);
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        vm.chainId(LASNA);
        vm.prank(SYS);
        uint256 g = gasleft();
        reg.react(r);
        uint256 used = g - gasleft();
        uint256 budget = used + 2 * LIVE_CB_BOUND;
        emit log_named_uint("cut reaction estimate", budget);
        assertLt(budget, 700_000);
        assertEq(_state(id), reg.FUNDING());
    }
}
