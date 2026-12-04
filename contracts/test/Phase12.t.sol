// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {WatchHarness} from "./WatchHarness.sol";
import {MockAavePool} from "./Phase4.t.sol";
import {KUSD} from "../src/shared/KUSD.sol";
import {KarryrPayout, IMandateRelay, IMandates} from "../src/shared/KarryrPayout.sol";
import {KarryrControl, IExDividend} from "../src/shared/KarryrControl.sol";
import {KarryrMandateRelay} from "../src/shared/KarryrMandateRelay.sol";
import {KarryrMandateInbox, IMandateExec} from "../src/base/KarryrMandateInbox.sol";
import {KarryrMandateAgent} from "../src/reactive/KarryrMandateAgent.sol";
import {KarryrMandates, IReinvestPool} from "../src/base/KarryrMandates.sol";
import {KarryrUsdRouter} from "../src/base/KarryrUsdRouter.sol";
import {KarryrPool} from "../src/base/KarryrPool.sol";
import {KarryrEscrow} from "../src/base/KarryrEscrow.sol";
import {IAavePool} from "../src/interfaces/IAavePool.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// Everything the description promised that Phase 1-11 did not have: cross-chain mandates (a dividend on Unichain
/// repays Aave on Base: RESERVED -> FUNDED -> EXECUTED -> CONSUMED, or VOID -> CANCELLED to the wallet), claim payout
/// destination, settlement conservation, the escrow adapter, a reinvest price limit, reverse splits, the post-split
/// continuity check before resume, and the Watchdog's funding alarm.
contract Phase12Test is WatchHarness {
    uint256 constant APS = 500_000;
    KUSD usdc;
    MockAavePool aave;
    KarryrUsdRouter router;
    KarryrMandates mandates;
    KarryrPool poolA;
    KarryrMandateRelay relay;
    KarryrMandateInbox inbox;
    KarryrMandateAgent agent;
    KarryrEscrow escrow;
    address carol = makeAddr("carol");
    address savings = makeAddr("savings");
    bool starveInbox;

    function setUp() public override {
        super.setUp();
        vm.chainId(BASE);
        usdc = new KUSD();
        aave = new MockAavePool();
        poolA = new KarryrPool(a.stock, IERC20(address(a.cash)));
        router = new KarryrUsdRouter(IERC20(address(a.cash)), IERC20(address(usdc)));
        mandates = new KarryrMandates(IERC20(address(a.cash)), IERC20(address(usdc)), IAavePool(address(aave)), router, IReinvestPool(address(poolA)));
        mandates.setPayout(address(a.payout));
        a.payout.setMandates(IMandates(address(mandates)));
        usdc.mint(address(router), 100_000e6);
        // cross-chain mandate wiring (agent address precomputed: relay and inbox accept only its callbacks)
        uint64 n = vm.getNonce(address(this));
        address agentAddr = vm.computeCreateAddress(address(this), n + 2);
        vm.chainId(UNI);
        relay = new KarryrMandateRelay(proxy, agentAddr, IERC20(address(b.cash)), address(b.payout), BASE);
        vm.chainId(BASE);
        inbox = new KarryrMandateInbox(proxy, agentAddr, IERC20(address(a.cash)), IMandateExec(address(mandates)));
        vm.chainId(LASNA);
        agent = new KarryrMandateAgent(UNI, address(relay), BASE, address(inbox));
        assertEq(address(agent), agentAddr);
        vm.chainId(UNI);
        b.payout.setRelay(IMandateRelay(address(relay)));
        vm.chainId(BASE);
        mandates.setIncomeSource(address(inbox), true);
        a.cash.mint(address(inbox), 10_000e6); // the destination float
        chainOf[address(relay)] = UNI;
        chainOf[address(inbox)] = BASE;
        extraReactives.push(address(agent));
        // escrow adapter
        escrow = new KarryrEscrow(a.stock);
        chainOf[address(escrow)] = BASE;
        vm.chainId(LASNA);
        reg.addCustodian(BASE, address(escrow));
    }

    // deliver: the rvm slot gets the reactive contract that requested the callback
    function _deliverAll() internal returns (Vm.Log[] memory logs) {
        vm.recordLogs();
        uint256 n = sys.cbCount();
        for (; cbDone < n; cbDone++) {
            ISystemContract.CallbackConfiguration_V_1_0 memory c = sys.cb(cbDone);
            bytes memory p = c.payload;
            address rvm = (c.recipient == address(relay) || c.recipient == address(inbox)) ? address(agent) : address(reg);
            assembly { mstore(add(p, 36), rvm) }
            vm.chainId(c.chainId);
            if (starveInbox && c.recipient == address(inbox) && bytes4(p) == KarryrMandateInbox.execute.selector) continue;
            vm.prank(proxy);
            (bool ok,) = c.recipient.call{gas: c.gasLimit - PROXY_OVERHEAD}(p);
            ok;
        }
        logs = vm.getRecordedLogs();
    }

    function _agentCron() internal {
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        _reactTo(address(agent), r);
    }

    /// Relays logs to every subscribed reactive contract, delivers the callbacks they request, and repeats with the
    /// logs that produced (reactive contracts' own events included) until the system is quiet.
    function _settle(Vm.Log[] memory logs) internal {
        for (uint256 k; k < 10; k++) {
            vm.recordLogs();
            _relay(logs);
            Vm.Log[] memory emitted = vm.getRecordedLogs();
            Vm.Log[] memory cbLogs = _deliverAll();
            logs = new Vm.Log[](emitted.length + cbLogs.length);
            for (uint256 i; i < emitted.length; i++) logs[i] = emitted[i];
            for (uint256 i; i < cbLogs.length; i++) logs[emitted.length + i] = cbLogs[i];
            if (logs.length == 0) break;
        }
    }

    function _step() internal {
        vm.recordLogs();
        _cron();
        if (wd.cronOn()) _wdCron();
        if (agent.cronOn()) _agentCron();
        _settle(vm.getRecordedLogs());
    }

    function _dividendWithBobOnUni(uint256 bobShares) internal returns (uint256 id) {
        _issue(alice, 100e18);
        _issue(bob, bobShares);
        _relay(_bridgeAtoB(bob, bobShares, bob));
        vm.warp(block.timestamp + DELAY);
        _step();
        vm.chainId(BASE);
        uint256 rt = block.timestamp + 20;
        vm.recordLogs();
        id = issuer.declareDividend(APS, rt, rt + 120);
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _step();
        vm.warp(rt + 120 + 60);
    }

    // ------------------------------------------------------------------ cross-chain mandates

    function test_crossChainMandate_unichainDividendRepaysAaveOnBase() public {
        vm.chainId(UNI);
        vm.prank(bob);
        relay.setRemote(true);
        vm.chainId(BASE);
        vm.prank(bob);
        mandates.setMandate(8000, 0, 2000, savings);
        aave.setDebt(bob, 1000e6);
        uint256 id = _dividendWithBobOnUni(100e18);
        _step(); // pay command -> Unichain Payout reserves Bob's 50 in the relay -> agent -> Base inbox executes
        _step();
        vm.chainId(UNI);
        bytes32 ref = relay.refOf(id, bob);
        (, uint128 amt, uint8 st) = relay.recs(ref);
        assertEq(amt, 50e6);
        assertEq(st, relay.CONSUMED(), "RESERVED -> CONSUMED");
        assertEq(b.cash.balanceOf(bob), 0, "nothing paid to Bob's wallet on Unichain");
        assertEq(aave.debt(bob), 1000e6 - 40e6, "80% repaid Aave on Base");
        vm.chainId(BASE);
        assertEq(a.cash.balanceOf(savings), 10e6, "20% saved on Base");
        assertEq(inbox.status(ref), inbox.EXECUTED());
        assertEq(a.cash.balanceOf(address(inbox)), 10_000e6 - 50e6, "Base float paid it");
        vm.chainId(UNI);
        assertEq(relay.float(), 50e6, "the Unichain relay keeps the matching cash: only the net ever needs to move");
        (,, uint8 ast,,) = agent.refs(ref);
        assertEq(ast, agent.CONSUMED());
        // re-delivery of any step changes nothing
        _step();
        assertEq(aave.debt(bob), 960e6);
    }

    function test_crossChainMandate_destinationNeverExecutes_voidThenRefundOnce() public {
        vm.chainId(UNI);
        vm.prank(bob);
        relay.setRemote(true);
        vm.chainId(BASE);
        vm.prank(bob);
        mandates.setMandate(10_000, 0, 0, address(0));
        aave.setDebt(bob, 1000e6);
        starveInbox = true;
        uint256 id = _dividendWithBobOnUni(100e18);
        _step();
        vm.chainId(UNI);
        bytes32 ref = relay.refOf(id, bob);
        for (uint256 k; k < 3; k++) {
            vm.warp(block.timestamp + 90);
            _step();
        }
        (,, uint8 st,,) = agent.refs(ref);
        assertEq(st, agent.CANCELLED(), "3 failed executes -> void confirmed -> cancel");
        vm.chainId(UNI);
        assertEq(b.cash.balanceOf(bob), 50e6, "refunded to Bob's wallet on Unichain");
        assertEq(aave.debt(bob), 1000e6, "never repaid");
        vm.chainId(BASE);
        assertEq(inbox.status(ref), inbox.VOIDED());
        // a late execute after the void is a no-op: never paid twice
        starveInbox = false;
        vm.prank(proxy);
        inbox.execute(address(agent), ref, bob, 50e6);
        assertEq(aave.debt(bob), 1000e6);
    }

    function test_crossChainMandate_onlyPayoutReserves_onlyAgentConsumes() public {
        vm.chainId(UNI);
        vm.expectRevert(KarryrMandateRelay.NotPayout.selector);
        relay.reserve(1, bob, 1);
        vm.prank(proxy);
        vm.expectRevert();
        relay.consume(address(0xBAD), bytes32(0));
        vm.chainId(BASE);
        vm.prank(proxy);
        vm.expectRevert();
        inbox.execute(address(0xBAD), bytes32(0), bob, 1);
    }

    // ------------------------------------------------------------------ claims destination + settlement conservation

    function test_payTo_andSettlementConservation() public {
        _issue(alice, 100e18);
        _issue(carol, 60e18);
        vm.chainId(BASE);
        address cold = makeAddr("aliceCold");
        vm.prank(alice);
        a.payout.setPayTo(cold);
        uint256 rt = block.timestamp + 20;
        vm.recordLogs();
        uint256 id = issuer.declareDividend(APS, rt, rt + 120);
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _step();
        vm.chainId(BASE);
        (uint256 alloc, uint256 paid, uint256 out, bool ok) = a.payout.settlement(id);
        assertEq(alloc, 80e6);
        assertEq(paid, 0);
        assertEq(out, 80e6);
        assertTrue(ok);
        vm.warp(rt + 120 + 60);
        _step();
        vm.chainId(BASE);
        assertEq(a.cash.balanceOf(cold), 50e6, "paid to the authorized destination");
        assertEq(a.cash.balanceOf(alice), 0);
        (alloc, paid, out, ok) = a.payout.settlement(id);
        assertEq(paid, 80e6);
        assertEq(out, 0);
        assertTrue(ok, "allocated = paid + outstanding");
    }

    // ------------------------------------------------------------------ escrow adapter

    function test_escrow_incomeFollowsTheAgreement() public {
        _issue(alice, 100e18);
        vm.chainId(BASE);
        vm.recordLogs();
        vm.startPrank(alice);
        a.stock.approve(address(escrow), type(uint256).max);
        escrow.create(bob, 40e18, carol, true, uint64(block.timestamp + 30 days)); // income to the beneficiary
        escrow.create(bob, 20e18, carol, false, uint64(block.timestamp + 30 days)); // income stays with alice
        vm.stopPrank();
        _relay(vm.getRecordedLogs());
        vm.chainId(BASE);
        uint256 rt = block.timestamp + 20;
        vm.recordLogs();
        uint256 id = issuer.declareDividend(APS, rt, rt + 120);
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _step();
        assertEq(a.payout.entitlement(id, bob), 20e6, "40 escrowed for bob, income to bob");
        assertEq(a.payout.entitlement(id, alice), 30e6, "40 in wallet + 20 escrowed with income to alice");
        assertEq(a.payout.entitlement(id, address(escrow)), 0, "the escrow contract is never paid");
        vm.prank(carol);
        escrow.release(0);
        assertEq(a.stock.rawBalanceOf(bob), 40e18);
        vm.expectRevert(KarryrEscrow.NotAllowed.selector);
        escrow.refund(1);
    }

    // ------------------------------------------------------------------ reinvest price limit

    function test_reinvest_respectsPriceLimit() public {
        _issue(address(this), 1000e18);
        vm.chainId(BASE);
        a.cash.mint(address(this), 100_000e6);
        a.stock.approve(address(poolA), type(uint256).max);
        a.cash.approve(address(poolA), type(uint256).max);
        vm.recordLogs();
        poolA.addLiquidity(1000e18, 100_000e6); // $100
        _relay(vm.getRecordedLogs());
        _issue(alice, 100e18);
        vm.chainId(BASE);
        vm.startPrank(alice);
        mandates.setMandate(0, 10_000, 0, address(0));
        mandates.setReinvestMaxPrice(90e6); // will not buy above $90
        vm.stopPrank();
        uint256 rt = block.timestamp + 20;
        vm.recordLogs();
        issuer.declareDividend(APS, rt, rt + 120);
        _relay(vm.getRecordedLogs());
        vm.warp(rt + 60);
        _step();
        vm.warp(rt + 180);
        _step();
        vm.chainId(BASE);
        assertEq(a.stock.rawBalanceOf(alice), 100e18, "pool at $100 > limit: nothing bought");
        assertEq(a.cash.balanceOf(alice), 50e6, "fallback: to the wallet");
    }

    // ------------------------------------------------------------------ reverse split + continuity check

    function _wireSplitTargets() internal {
        vm.chainId(BASE);
        poolA.setControl(address(a.control));
        a.lending.setControl(address(a.control));
        b.lending.setControl(address(b.control));
        address[] memory ta = new address[](2);
        ta[0] = address(a.lending);
        ta[1] = address(poolA);
        a.control.setSplitTargets(a.stock, ta, IExDividend(address(poolA)));
        address[] memory tb = new address[](1);
        tb[0] = address(b.lending);
        vm.chainId(UNI);
        b.control.setSplitTargets(b.stock, tb, IExDividend(address(0)));
        _issue(address(this), 1000e18);
        vm.chainId(BASE);
        a.cash.mint(address(this), 100_000e6);
        a.stock.approve(address(poolA), type(uint256).max);
        a.cash.approve(address(poolA), type(uint256).max);
        vm.recordLogs();
        poolA.addLiquidity(1000e18, 100_000e6);
        _relay(vm.getRecordedLogs());
    }

    function test_reverseSplit_1for10() public {
        _wireSplitTargets();
        _issue(alice, 100e18);
        vm.chainId(BASE);
        uint256 eff = block.timestamp + 120;
        vm.recordLogs();
        uint256 sid = issuer.declareSplit(1, 10, eff);
        _relay(vm.getRecordedLogs());
        vm.warp(eff - 30);
        _step();
        vm.warp(eff);
        _step();
        _step();
        (uint8 st,,,,) = reg.splits(sid);
        assertEq(st, reg.S_DONE());
        vm.chainId(BASE);
        assertEq(a.stock.multiplier(), 0.1e18);
        assertEq(a.stock.balanceOf(alice), 10e18, "100 -> 10 shares");
        assertEq(poolA.price(), 1000e6, "$100 -> $1,000");
        assertEq(a.lending.price(), 1000e6);
        assertFalse(a.stock.paused());
    }

    function test_resumeBlockedUntilPriceContinuityHolds() public {
        _wireSplitTargets();
        vm.chainId(BASE);
        uint256 eff = block.timestamp + 120;
        vm.recordLogs();
        uint256 sid = issuer.declareSplit(10, 1, eff);
        _relay(vm.getRecordedLogs());
        vm.warp(eff - 30);
        _step();
        vm.warp(eff);
        // commit lands; then the pool price is pushed off its expected level before the resume arrives
        vm.recordLogs();
        _cron();
        _relay(vm.getRecordedLogs()); // commit requested
        vm.recordLogs();
        _relay(_deliverAll()); // commit lands on both chains; their acks make the Register request the resume
        Vm.Log[] memory resumeReq = vm.getRecordedLogs();
        vm.chainId(BASE);
        vm.store(address(poolA), bytes32(uint256(2)), bytes32(uint256(105_000e6))); // reserveCash off by 5%
        _settle(resumeReq); // the Watchdog tracks the resume; Base reverts it (no Ack), Unichain resumes
        (uint8 st,,,,) = reg.splits(sid);
        assertEq(st, reg.S_RESUMING(), "Base did not ack the resume");
        assertTrue(a.stock.paused(), "Base stays restricted");
        vm.store(address(poolA), bytes32(uint256(2)), bytes32(uint256(100_000e6)));
        vm.warp(block.timestamp + wd.ACK_TIMEOUT());
        _step();
        _step();
        (st,,,,) = reg.splits(sid);
        assertEq(st, reg.S_DONE(), "resent resume succeeds once the price is consistent");
        assertFalse(a.stock.paused());
    }

    // ------------------------------------------------------------------ funding alarm

    function test_watchdog_fundingAlarm_andOutageWindow() public {
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70; // Cron100
        vm.mockCall(SYS, abi.encodeWithSignature("debt(address)", address(reg)), abi.encode(uint256(5e15)));
        vm.recordLogs();
        _reactTo(address(wd), r);
        uint256 t0 = wd.outageSince();
        assertGt(t0, 0);
        vm.warp(t0 + 600);
        vm.mockCall(SYS, abi.encodeWithSignature("debt(address)", address(reg)), abi.encode(uint256(0)));
        _reactTo(address(wd), r);
        assertEq(wd.outageSince(), 0);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool alarm;
        bool ended;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics[0] == keccak256("FundingAlarm(address,uint256,uint256)")) alarm = true;
            if (logs[i].topics[0] == keccak256("OutageEnded(address,uint256,uint256)")) {
                (uint256 from, uint256 to) = abi.decode(logs[i].data, (uint256, uint256));
                assertEq(from, t0);
                assertEq(to, t0 + 600);
                ended = true;
            }
        }
        assertTrue(alarm && ended);
    }
}
