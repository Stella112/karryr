// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Harness} from "./Harness.sol";
import {KarryrPayout} from "../src/shared/KarryrPayout.sol";
import {KarryrRegister} from "../src/reactive/KarryrRegister.sol";
import {KarryrVesting} from "../src/base/KarryrVesting.sol";
import {KarryrClaimLink, IHeldPayout} from "../src/base/KarryrClaimLink.sol";
import {KarryrVault} from "../src/base/KarryrVault.sol";

/// KARRYR Rights adapters (vesting, claim link, vault) and KARRYR Claims (non-transferable records; selling after
/// the record date keeps the claim).
contract Phase7Test is Harness {
    uint256 constant APS = 500_000; // 0.5 kUSD per share
    KarryrVesting vesting;
    KarryrClaimLink link;
    KarryrVault vault;
    address dami = makeAddr("dami");
    address ezra = makeAddr("ezra");
    address carol = makeAddr("carol");
    address buyer = makeAddr("buyer");
    bytes32 constant CODE = keccak256("ezra-secret");

    function setUp() public override {
        super.setUp();
        vm.chainId(BASE);
        vesting = new KarryrVesting(a.stock);
        link = new KarryrClaimLink(a.stock, IERC20(address(a.cash)), IHeldPayout(address(a.payout)));
        vault = new KarryrVault(a.stock);
        chainOf[address(vesting)] = BASE;
        chainOf[address(link)] = BASE;
        chainOf[address(vault)] = BASE;
        vm.chainId(LASNA);
        reg.addCustodian(BASE, address(vesting));
        reg.addCustodian(BASE, address(link));
        reg.addCustodian(BASE, address(vault));
        vm.chainId(BASE);
    }

    function _do() internal {
        vm.chainId(BASE);
        vm.recordLogs();
    }

    function _done() internal {
        _relay(vm.getRecordedLogs());
    }

    function _tick() internal {
        _cron();
        _relay(_deliverCallbacks());
    }

    function _declare() internal returns (uint256 id, uint256 rt, uint256 pt) {
        vm.chainId(BASE);
        rt = block.timestamp + 20;
        pt = rt + 120;
        vm.recordLogs();
        id = issuer.declareDividend(APS, rt, pt);
        _relay(vm.getRecordedLogs());
    }

    function _ent(uint256 id, address w) internal view returns (uint256) {
        return a.payout.entitlement(id, w);
    }

    function _state(uint256 id) internal view returns (uint8 st) {
        (st,,,,,,,,,) = reg.divs(id);
    }

    function _grant(address to, uint256 raw, uint64 cliff, uint64 dur) internal {
        _issue(address(this), raw);
        _do();
        a.stock.approve(address(vesting), type(uint256).max);
        vesting.grant(to, raw, uint64(block.timestamp), cliff, dur);
        _done();
    }

    function _gift(uint256 raw) internal returns (uint256 gid, address held) {
        _issue(address(this), raw);
        _do();
        a.stock.approve(address(link), type(uint256).max);
        gid = link.create(raw, keccak256(abi.encode(CODE)));
        _done();
        (,,, held,,,) = link.gifts(gid);
    }

    function _vaultDeposit(address u, uint256 raw) internal {
        _issue(u, raw);
        _do();
        vm.startPrank(u);
        a.stock.approve(address(vault), type(uint256).max);
        vault.deposit(raw);
        vm.stopPrank();
        _done();
    }

    // ------------------------------------------------------------------ vesting

    function test_vesting_unvestedSharesPayTheGrantee() public {
        _issue(alice, 50e18);
        _grant(dami, 100e18, 30 days, 365 days);
        (uint256 id, uint256 rt,) = _declare();
        vm.warp(rt + 60);
        _tick();
        assertEq(_state(id), reg.OPEN());
        assertEq(_ent(id, dami), 50e6, "100 unvested shares -> grantee");
        assertEq(_ent(id, address(vesting)), 0, "vesting contract gets nothing");
        assertEq(_ent(id, alice), 25e6);
    }

    function test_vesting_partlyReleasedBeforeRecordTime() public {
        _grant(dami, 100e18, 0, 100);
        vm.warp(block.timestamp + 25);
        _do();
        vm.prank(dami);
        vesting.release(0); // 25 vested -> wallet
        _done();
        (uint256 id, uint256 rt,) = _declare();
        vm.warp(rt + 60);
        _tick();
        assertEq(_ent(id, dami), 50e6, "25 in wallet + 75 still held for dami, one entitlement");
        assertEq(a.payout.beneficiaries(id).length, 1, "dami appears once");
    }

    // ------------------------------------------------------------------ claim link

    function test_claimLink_dividendHeldUntilClaimed() public {
        _issue(alice, 60e18);
        (uint256 gid, address held) = _gift(40e18);
        (uint256 id, uint256 rt, uint256 pt) = _declare();
        vm.warp(rt + 60);
        _tick();
        assertEq(_ent(id, held), 20e6, "unclaimed gift: entitlement on the held beneficiary");
        assertEq(_ent(id, address(link)), 0);
        vm.warp(pt + 60);
        _tick(); // pay-time command
        (,,,,, uint256 heldCash,) = link.gifts(gid);
        assertEq(heldCash, 20e6, "held in the claim link");
        assertEq(a.cash.balanceOf(held), 0, "nothing sent to the keyless address");

        // ezra claims later: commit, then reveal in a later block
        vm.prank(ezra);
        link.commitClaim(gid, keccak256(abi.encode(CODE, ezra)));
        vm.prank(ezra);
        vm.expectRevert(KarryrClaimLink.SameBlock.selector);
        link.claim(gid, CODE);
        vm.roll(block.number + 1);
        vm.prank(buyer); // knows the code from the mempool but has no commitment
        vm.expectRevert(KarryrClaimLink.NoCommit.selector);
        link.claim(gid, CODE);
        _do();
        vm.prank(ezra);
        link.claim(gid, CODE);
        _done();
        assertEq(a.stock.rawBalanceOf(ezra), 40e18);
        assertEq(a.cash.balanceOf(ezra), 20e6, "held dividend delivered on claim");
    }

    function test_claimLink_claimedBeforePay_forwardedAtPay() public {
        (uint256 gid, address held) = _gift(40e18);
        (uint256 id, uint256 rt, uint256 pt) = _declare();
        vm.warp(rt + 60);
        _tick();
        vm.prank(ezra);
        link.commitClaim(gid, keccak256(abi.encode(CODE, ezra)));
        vm.roll(block.number + 1);
        _do();
        vm.prank(ezra);
        link.claim(gid, CODE);
        _done();
        assertEq(_ent(id, held), 20e6, "record-date claim unchanged by the claim");
        vm.warp(pt + 60);
        _tick();
        assertEq(a.cash.balanceOf(ezra), 20e6, "forwarded to the claimer at pay time");
        assertEq(_state(id), reg.CLOSED());
    }

    function test_heldAddress_cannotBeHijacked() public {
        address h = a.payout.heldAddress(address(link), bytes32(uint256(0)));
        (, address held) = _gift(1e18);
        assertEq(h, held);
        vm.prank(address(link));
        vm.expectRevert(KarryrPayout.AlreadySet.selector);
        a.payout.registerHeld(bytes32(uint256(0)));
        // anyone else registering derives a different address: alice's real address can never be redirected
        vm.prank(buyer);
        address other = a.payout.registerHeld(bytes32(uint256(0)));
        assertTrue(other != held && other != alice);
        assertEq(a.payout.heldBy(alice), address(0));
    }

    // ------------------------------------------------------------------ vault

    function test_vault_dividendProRataToShareholders() public {
        _vaultDeposit(alice, 60e18);
        _vaultDeposit(bob, 40e18);
        _do();
        vm.prank(bob);
        vault.transfer(carol, 20e18); // vault shares move -> attribution moves
        _done();
        (uint256 id, uint256 rt,) = _declare();
        vm.warp(rt + 60);
        _tick();
        assertEq(_ent(id, alice), 30e6);
        assertEq(_ent(id, bob), 10e6);
        assertEq(_ent(id, carol), 10e6);
        assertEq(_ent(id, address(vault)), 0);
    }

    function test_vault_donationUnattributed_withheld() public {
        _vaultDeposit(alice, 60e18);
        _issue(bob, 10e18);
        _do();
        vm.prank(bob);
        a.stock.transferRaw(address(vault), 10e18); // not backed by vault shares
        _done();
        (uint256 id, uint256 rt,) = _declare();
        vm.warp(rt + 60);
        _tick();
        (,,,,,,, int256 withheld,,) = reg.divs(id);
        assertEq(_ent(id, alice), 30e6);
        assertEq(withheld, 5e6);
    }

    // ------------------------------------------------------------------ KARRYR Claims

    function test_claims_sellingAfterRecordDateKeepsClaim() public {
        _issue(alice, 100e18);
        _vaultDeposit(bob, 40e18);
        (uint256 id, uint256 rt, uint256 pt) = _declare();
        vm.warp(rt + 5);
        _do();
        vm.prank(alice);
        a.stock.transferRaw(buyer, 100e18); // alice sells everything after the record date
        vm.prank(bob);
        vault.transfer(buyer, 40e18); // bob sells his vault shares too
        _done();
        vm.warp(rt + 60);
        _tick();
        vm.chainId(BASE);
        (uint256 cid, uint256 amt, bool paid) = a.payout.claimOf(id, alice);
        assertEq(cid, BASE);
        assertEq(amt, 50e6);
        assertFalse(paid);
        assertEq(_ent(id, bob), 20e6);
        assertEq(_ent(id, buyer), 0, "the buyer has no claim on this record date");
        vm.warp(pt + 60);
        _tick();
        assertEq(a.cash.balanceOf(alice), 50e6);
        assertEq(a.cash.balanceOf(bob), 20e6);
        (,, paid) = a.payout.claimOf(id, alice);
        assertTrue(paid);
    }

    function test_allCustodyTypesInOneDividend() public {
        _issue(alice, 100e18);
        _grant(dami, 80e18, 30 days, 365 days);
        (, address held) = _gift(40e18);
        _vaultDeposit(bob, 60e18);
        _do();
        vm.startPrank(alice);
        a.stock.approve(address(a.lending), type(uint256).max);
        a.lending.deposit(20e18);
        vm.stopPrank();
        _done();
        (uint256 id, uint256 rt,) = _declare();
        vm.warp(rt + 60);
        _tick();
        assertEq(_state(id), reg.OPEN());
        assertEq(_ent(id, alice), 50e6, "80 wallet + 20 collateral");
        assertEq(_ent(id, dami), 40e6);
        assertEq(_ent(id, held), 20e6);
        assertEq(_ent(id, bob), 30e6);
        assertEq(_ent(id, address(vesting)) + _ent(id, address(link)) + _ent(id, address(vault)) + _ent(id, address(a.lending)), 0);
        (,,,,, int256 total, int256 allocated, int256 withheld, int256 residual,) = reg.divs(id);
        assertEq(total, allocated + withheld + residual);
        assertEq(allocated, 140e6);
    }

    function test_addCustodian_ownerOnce() public {
        vm.prank(alice);
        vm.expectRevert(KarryrRegister.NotOwner.selector);
        reg.addCustodian(BASE, address(1));
        vm.expectRevert(KarryrRegister.AlreadySet.selector);
        reg.addCustodian(BASE, address(vault));
        vm.expectRevert(KarryrRegister.AlreadySet.selector);
        reg.addCustodian(999, address(2)); // unknown chain
    }
}
