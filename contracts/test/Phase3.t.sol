// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {Harness} from "./Harness.sol";
import {KarryrPayout} from "../src/shared/KarryrPayout.sol";
import {KarryrLending} from "../src/shared/KarryrLending.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";

/// KARRYR Rights: shares deposited as loan collateral earn the dividend for the depositor, never the lending
/// contract. Matrix case 8 plus record-time edges and destination re-verification of custody.
contract Phase3Test is Harness {
    uint256 constant APS = 500_000; // 0.5 kUSD per share
    address carol = makeAddr("carol");

    function _declare(uint256 rtIn) internal returns (uint256 id, uint256 rt) {
        vm.chainId(BASE);
        rt = block.timestamp + rtIn;
        vm.recordLogs();
        id = issuer.declareDividend(APS, rt, rt + 60);
        _relay(vm.getRecordedLogs());
    }

    function _xfer(address from, address to, uint256 raw) internal {
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(from);
        a.stock.transferRaw(to, raw);
        _relay(vm.getRecordedLogs());
    }

    function _deposit(address user, uint256 raw) internal {
        vm.chainId(BASE);
        vm.recordLogs();
        vm.startPrank(user);
        a.stock.approve(address(a.lending), type(uint256).max);
        a.lending.deposit(raw);
        vm.stopPrank();
        _relay(vm.getRecordedLogs());
    }

    function _withdraw(address user, uint256 raw) internal {
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(user);
        a.lending.withdraw(raw);
        _relay(vm.getRecordedLogs());
    }

    function _tick() internal {
        _cron();
        _relay(_deliverCallbacks());
    }

    function _ent(address who) internal view returns (uint256) {
        return a.payout.entitlement(1, who);
    }

    function _div() internal view returns (uint8 st, int256 total, int256 allocated, int256 withheld, int256 residual) {
        (st,,,,, total, allocated, withheld, residual,) = reg.divs(1);
    }

    // ------------------------------------------------------------------ lending basics

    function test_lending_depositBorrowHealthAndCheckpoints() public {
        _issue(bob, 100e18);
        _deposit(bob, 40e18);
        assertEq(a.lending.collateralValue(bob), 4000e6); // 40 x $100
        vm.chainId(BASE);
        vm.prank(bob);
        a.lending.borrow(2000e6);
        vm.prank(bob);
        vm.expectRevert(KarryrLending.Unhealthy.selector);
        a.lending.borrow(1);
        assertEq(a.lending.custodyRawAt(bob, block.timestamp), 40e18);
        assertEq(a.lending.custodyRawAt(bob, block.timestamp - 1), 0);
        assertEq(reg.custody(BASE, address(a.lending), bob), 40e18);
    }

    // ------------------------------------------------------------------ matrix 8

    function test_m8_collateralDepositorPaidLendingNot() public {
        _issue(alice, 100e18);
        _xfer(alice, bob, 60e18);
        _deposit(bob, 40e18);
        vm.chainId(BASE);
        vm.prank(bob);
        a.lending.borrow(1000e6);
        (uint256 id, uint256 rt) = _declare(20);
        vm.warp(rt + 60);
        _tick();
        (uint8 st, int256 total, int256 allocated, int256 withheld, int256 residual) = _div();
        assertEq(st, reg.OPEN());
        assertEq(_ent(alice), 20e6);
        assertEq(_ent(bob), 30e6, "bob: 20 in wallet + 40 as collateral");
        assertEq(_ent(address(a.lending)), 0, "lending contract gets nothing");
        assertEq(total, 50e6);
        assertEq(allocated, 50e6);
        assertEq(withheld, 0);
        assertEq(residual, 0);

        vm.warp(rt + 60);
        address[] memory w = new address[](3);
        w[0] = alice;
        w[1] = bob;
        w[2] = address(a.lending);
        a.payout.pushPay(id, w);
        assertEq(a.cash.balanceOf(address(a.lending)), RESERVE - 1000e6, "lending only lost what bob borrowed");
        assertEq(a.cash.balanceOf(bob), 1000e6 + 30e6);
    }

    function test_depositAfterRecordTime_stillDirectHolder() public {
        _issue(bob, 60e18);
        (, uint256 rt) = _declare(20);
        vm.warp(rt + 5);
        _deposit(bob, 40e18);
        vm.warp(rt + 60);
        _tick();
        assertEq(_ent(bob), 30e6);
        assertEq(_ent(address(a.lending)), 0);
        (,,, int256 withheld,) = _div();
        assertEq(withheld, 0);
    }

    function test_withdrawAfterRecordTime_custodyStillAttributed() public {
        _issue(bob, 60e18);
        _deposit(bob, 40e18);
        (, uint256 rt) = _declare(20);
        vm.warp(rt + 5);
        _withdraw(bob, 40e18);
        vm.warp(rt + 60);
        _tick();
        assertEq(_ent(bob), 30e6);
        assertEq(_ent(address(a.lending)), 0);
    }

    function test_liquidatedAfterRecordTime_depositorKeepsEntitlement() public {
        _issue(bob, 40e18);
        _deposit(bob, 40e18);
        vm.chainId(BASE);
        vm.prank(bob);
        a.lending.borrow(2000e6);
        (, uint256 rt) = _declare(20);
        vm.warp(rt + 5);
        a.lending.setPrice(50e6); // value 2000, threshold 1600 < debt 2000
        a.cash.mint(carol, 2000e6);
        vm.chainId(BASE);
        vm.recordLogs();
        vm.startPrank(carol);
        a.cash.approve(address(a.lending), type(uint256).max);
        a.lending.liquidate(bob);
        vm.stopPrank();
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _tick();
        assertEq(_ent(bob), 20e6, "bob held 40 as collateral at the record time");
        assertEq(_ent(carol), 0, "liquidator bought after the record time");
    }

    function test_unattributedTokensInLendingAreWithheld() public {
        _issue(alice, 100e18);
        _deposit(alice, 30e18);
        _xfer(alice, address(a.lending), 10e18); // sent directly, nobody's collateral
        (, uint256 rt) = _declare(20);
        vm.warp(rt + 60);
        _tick();
        (uint8 st, int256 total, int256 allocated, int256 withheld, int256 residual) = _div();
        assertEq(st, reg.OPEN());
        assertEq(_ent(alice), 45e6, "60 wallet + 30 collateral");
        assertEq(_ent(address(a.lending)), 0);
        assertEq(withheld, 5e6, "10 unattributed shares");
        assertEq(total, allocated + withheld + residual);
        (,,,, uint256 wRaw,,) = a.payout.actions(1);
        assertEq(wRaw, 10e18);
    }

    function test_custodianWithNoDepositorsAtRecordTime() public {
        _issue(alice, 100e18);
        _xfer(alice, address(a.lending), 10e18);
        (, uint256 rt) = _declare(20);
        vm.warp(rt + 60);
        _tick();
        (uint8 st,,, int256 withheld,) = _div();
        assertEq(st, reg.OPEN());
        assertEq(withheld, 5e6);
        assertEq(_ent(alice), 45e6);
    }

    // ------------------------------------------------------------------ destination re-verification

    function test_payout_rejectsWrongCustodyAttribution() public {
        _issue(alice, 100e18);
        _deposit(alice, 40e18);
        vm.warp(block.timestamp + 10);
        uint256 rt = block.timestamp - 1;
        address[] memory holder = new address[](2);
        address[] memory ben = new address[](2);
        uint256[] memory raw = new uint256[](2);
        holder[0] = alice;
        ben[0] = alice;
        raw[0] = 60e18;
        holder[1] = address(a.lending);
        ben[1] = bob; // wrong: bob never deposited
        raw[1] = 40e18;
        bytes memory data = abi.encode(
            uint256(9), uint64(9), rt, rt, APS, holder, ben, raw, uint256(0),
            new bytes32[](0), new address[](0), new uint256[](0)
        );
        vm.chainId(BASE);
        vm.prank(address(a.control));
        vm.expectRevert(
            abi.encodeWithSelector(KarryrPayout.CustodyMismatch.selector, address(a.lending), bob, 40e18, 0)
        );
        a.payout.fundAndSet(address(0), data);

        // A custodian claimed as a direct holder is also rejected (its balance would be paid to the contract).
        ben[1] = address(a.lending);
        data = abi.encode(
            uint256(9), uint64(9), rt, rt, APS, holder, ben, raw, uint256(0),
            new bytes32[](0), new address[](0), new uint256[](0)
        );
        // This shape passes the balance check, so the Register must never send it: guarded by the Register test
        // below. Here we only assert the payout would credit the lending contract, documenting why attribution
        // must come from the Register's custody mirror.
        vm.prank(address(a.control));
        a.payout.fundAndSet(address(0), data);
        assertEq(a.payout.entitlement(9, address(a.lending)), 20e6);
    }

    function test_register_neverSendsCustodianAsDirectHolder() public {
        _issue(alice, 100e18);
        _deposit(alice, 40e18);
        (, uint256 rt) = _declare(20);
        vm.warp(rt + 60);
        _cron();
        (,,, bytes memory p) = _cbTuple(sys.cbCount() - 2); // Base fund command
        bytes memory inner;
        assembly {
            // skip selector(4) + rvm(32) + commandId(32) + offset(32) + length(32)
            let len := mload(add(p, 132))
            inner := mload(0x40)
            mstore(inner, len)
            let src := add(p, 164)
            for { let i := 0 } lt(i, len) { i := add(i, 32) } { mstore(add(add(inner, 32), i), mload(add(src, i))) }
            mstore(0x40, add(add(inner, 32), len))
        }
        (,,,,, address[] memory holder, address[] memory ben,,,,,) = abi.decode(
            inner,
            (uint256, uint64, uint256, uint256, uint256, address[], address[], uint256[], uint256, bytes32[], address[], uint256[])
        );
        for (uint256 i; i < holder.length; i++) {
            if (holder[i] == address(a.lending)) assertTrue(ben[i] != address(a.lending));
            assertTrue(ben[i] != address(a.lending));
        }
    }

    function _cbTuple(uint256 i) internal view returns (uint256 cid, address to, uint64 g, bytes memory p) {
        cid = sys.cb(i).chainId;
        to = sys.cb(i).recipient;
        g = sys.cb(i).gasLimit;
        p = sys.cb(i).payload;
    }

    // ------------------------------------------------------------------ gas: worst case entries

    uint256 constant LIVE_CB_BOUND = 60_000;

    function test_gas_cutWithManyDepositorsUnderBudget() public {
        _issue(alice, 1000e18);
        // 9 users + alice + lending = 11 holders; 10 depositors: 10 direct + 10 custody = 20 entries (the cap).
        for (uint256 i; i < 9; i++) {
            address u = address(uint160(0x2000 + i));
            _xfer(alice, u, 2e18);
            _deposit(u, 1e18);
        }
        _deposit(alice, 1e18);
        (, uint256 rt) = _declare(20);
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
        emit log_named_uint("cut reaction estimate (20 entries)", budget);
        assertLt(budget, 700_000);
        (uint8 st,,,,) = _div();
        assertEq(st, reg.FUNDING());
    }
}
