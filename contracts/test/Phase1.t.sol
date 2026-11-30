// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test, Vm} from "forge-std/Test.sol";
import {MockSystem} from "./MockSystem.sol";
import {KarryrStock} from "../src/shared/KarryrStock.sol";
import {KarryrBridge} from "../src/shared/KarryrBridge.sol";
import {KarryrControl} from "../src/shared/KarryrControl.sol";
import {KarryrRegister} from "../src/reactive/KarryrRegister.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";
import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";

/// Two-chain harness in one EVM: vm.chainId switches the "current chain", logs are relayed to react()
/// through the mock SYSTEM, and requested callbacks are executed as the proxy with the rvm id injected.
contract Phase1Test is Test {
    address constant SYS = 0x8888888888888888888888888888888888888888;
    address constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;
    uint256 constant BASE = 84532;
    uint256 constant UNI = 1301;
    uint256 constant LASNA = 5318007;
    uint256 constant DELAY = 30;

    MockSystem sys;
    KarryrRegister reg;
    address proxy = makeAddr("proxy");
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    struct Side {
        KarryrStock stock;
        KarryrBridge bridge;
        KarryrControl control;
    }

    Side a; // Base
    Side b; // Unichain
    mapping(address => uint256) chainOf;
    uint256 cbDone;
    uint256 cronBlock;

    function setUp() public {
        vm.etch(SYS, address(new MockSystem()).code);
        sys = MockSystem(payable(SYS));
        vm.warp(1_000_000);

        // Precompute the register address: in Foundry the test contract nonce bumps on 6 CREATEs and 4 calls.
        uint64 n0 = vm.getNonce(address(this));
        address predicted = vm.computeCreateAddress(address(this), n0 + 10);
        a = _deploySide(BASE, UNI, predicted);
        b = _deploySide(UNI, BASE, predicted);
        vm.chainId(LASNA);
        reg = new KarryrRegister(
            BASE,
            KarryrRegister.ChainCfg(address(a.stock), address(a.bridge), address(a.control)),
            UNI,
            KarryrRegister.ChainCfg(address(b.stock), address(b.bridge), address(b.control)),
            DELAY
        );
        assertEq(address(reg), predicted, "register address prediction");
    }

    function _deploySide(uint256 chainId, uint256 peer, address register) internal returns (Side memory s) {
        vm.chainId(chainId);
        s.control = new KarryrControl(proxy, register);
        s.stock = new KarryrStock("KARRYR Apple", "kAAPL", address(s.control));
        s.bridge = new KarryrBridge(s.stock, address(s.control), peer);
        s.stock.setBridge(address(s.bridge));
        s.control.setTargets(s.bridge);
        chainOf[address(s.stock)] = chainId;
        chainOf[address(s.bridge)] = chainId;
        chainOf[address(s.control)] = chainId;
    }

    // ------------------------------------------------------------------ harness

    function _relay(Vm.Log[] memory logs) internal {
        for (uint256 i; i < logs.length; i++) {
            uint256 cid = chainOf[logs[i].emitter];
            if (cid == 0 || !_subscribed(cid, logs[i].emitter, uint256(logs[i].topics[0]))) continue;
            _react(_toRecord(logs[i], cid, i));
        }
    }

    /// The network only delivers logs matching a subscription.
    function _subscribed(uint256 cid, address c, uint256 t0) internal view returns (bool) {
        uint256 n = sys.subCount();
        for (uint256 i; i < n; i++) {
            (uint256 sc, address sa, uint256 st0,,,) = sys.subs(i);
            if (sc == cid && sa == c && st0 == t0) return true;
        }
        return false;
    }

    function _toRecord(Vm.Log memory l, uint256 cid, uint256 idx) internal pure returns (IReactive.LogRecord memory r) {
        r.chainId = cid;
        r.contractAddress = l.emitter;
        r.topic0 = uint256(l.topics[0]);
        if (l.topics.length > 1) r.topic1 = uint256(l.topics[1]);
        if (l.topics.length > 2) r.topic2 = uint256(l.topics[2]);
        if (l.topics.length > 3) r.topic3 = uint256(l.topics[3]);
        r.data = l.data;
        r.txHash = uint256(keccak256(abi.encode(l.emitter, l.data, idx)));
        r.logIndex = idx;
    }

    function _react(IReactive.LogRecord memory r) internal {
        uint256 prev = block.chainid;
        vm.chainId(LASNA);
        vm.prank(SYS);
        reg.react(r);
        vm.chainId(prev);
    }

    function _cron() internal {
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        r.topic1 = ++cronBlock;
        _react(r);
    }

    /// Executes pending callbacks on their destination chain; returns the logs they produced.
    function _deliverCallbacks() internal returns (Vm.Log[] memory logs) {
        vm.recordLogs();
        uint256 n = sys.cbCount();
        for (; cbDone < n; cbDone++) {
            ISystemContract.CallbackConfiguration_V_1_0 memory c = sys.cb(cbDone);
            bytes memory p = c.payload;
            assembly { mstore(add(p, 36), sload(reg.slot)) } // inject rvm id over the address(0) placeholder
            vm.chainId(c.chainId);
            vm.prank(proxy);
            (bool ok,) = c.recipient.call{gas: c.gasLimit}(p);
            assertTrue(ok, "callback failed");
        }
        logs = vm.getRecordedLogs();
    }

    function _issue(address to, uint256 raw) internal {
        vm.chainId(BASE);
        vm.recordLogs();
        a.stock.issue(to, raw);
        _relay(vm.getRecordedLogs());
    }

    function _bridgeAtoB(address from, uint256 raw, address to) internal returns (Vm.Log[] memory logs) {
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(from);
        a.bridge.bridge(raw, UNI, to);
        logs = vm.getRecordedLogs();
    }

    function _assertLedger(int256 sA, int256 sB, int256 inT, int256 total) internal view {
        assertEq(reg.supply(BASE), sA, "supply base");
        assertEq(reg.supply(UNI), sB, "supply uni");
        assertEq(reg.inTransit(), inT, "in transit");
        assertEq(reg.totalIssued(), total, "total");
    }

    // ------------------------------------------------------------------ stock

    function test_stock_displayIsRawTimesMultiplier() public {
        vm.chainId(BASE);
        a.stock.issue(alice, 100e18);
        assertEq(a.stock.balanceOf(alice), 100e18);
        vm.prank(address(a.control));
        a.stock.setMultiplier(address(0), 10e18, 1);
        assertEq(a.stock.rawBalanceOf(alice), 100e18);
        assertEq(a.stock.balanceOf(alice), 1000e18);
        assertEq(a.stock.totalSupply(), 1000e18);
        vm.prank(alice);
        a.stock.transfer(bob, 50e18); // display units → 5e18 raw
        assertEq(a.stock.rawBalanceOf(bob), 5e18);
    }

    function test_stock_controlOnlyAndPause() public {
        vm.expectRevert(KarryrStock.NotControl.selector);
        a.stock.setMultiplier(address(0), 2e18, 1);
        vm.startPrank(address(a.control));
        a.stock.setPaused(address(0), 1, true);
        vm.expectRevert(KarryrStock.StaleEpoch.selector);
        a.stock.setMultiplier(address(0), 2e18, 0);
        vm.stopPrank();
        vm.expectRevert(KarryrStock.IsPaused.selector);
        a.stock.issue(alice, 1);
    }

    function test_stock_bridgeSetOnce() public {
        vm.expectRevert(KarryrStock.BridgeAlreadySet.selector);
        a.stock.setBridge(address(1));
    }

    // ------------------------------------------------------------------ bridge + control

    function test_bridge_guards() public {
        _issue(alice, 10e18);
        vm.chainId(BASE);
        vm.startPrank(alice);
        vm.expectRevert(KarryrBridge.BadDestination.selector);
        a.bridge.bridge(1e18, 999, bob);
        vm.expectRevert(KarryrBridge.ZeroAmount.selector);
        a.bridge.bridge(0, UNI, bob);
        vm.expectRevert(KarryrBridge.ZeroRecipient.selector);
        a.bridge.bridge(1e18, UNI, address(0));
        vm.stopPrank();
        vm.expectRevert(KarryrBridge.NotControl.selector);
        b.bridge.mint(address(0), bytes32(0), bob, 1);
    }

    function test_control_guards() public {
        vm.expectRevert(); // not the proxy
        b.control.bridgeMint(address(reg), bytes32(uint256(1)), bytes32(uint256(1)), bob, 1);
        vm.prank(proxy);
        vm.expectRevert(abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, alice, address(reg)));
        b.control.bridgeMint(alice, bytes32(uint256(1)), bytes32(uint256(1)), bob, 1);
    }

    function test_control_duplicateCommandAckedNotReexecuted() public {
        vm.chainId(UNI);
        vm.startPrank(proxy);
        b.control.bridgeMint(address(reg), bytes32(uint256(7)), bytes32(uint256(9)), bob, 5e18);
        vm.expectEmit(true, true, false, false, address(b.control));
        emit KarryrControl.Ack(bytes32(uint256(7)), UNI);
        b.control.bridgeMint(address(reg), bytes32(uint256(7)), bytes32(uint256(9)), bob, 5e18);
        vm.stopPrank();
        assertEq(b.stock.rawBalanceOf(bob), 5e18);
    }

    // ------------------------------------------------------------------ register

    function test_register_subscriptions() public view {
        assertEq(sys.subCount(), 8); // 4 per chain, cron not yet
        (,, uint256 t0,,,) = sys.subs(0);
        assertEq(t0, uint256(keccak256("Issued(address,uint256)")));
    }

    function test_register_fullBridgeWithDelay() public {
        _issue(alice, 100e18);
        _assertLedger(100e18, 0, 0, 100e18);

        Vm.Log[] memory burnLogs = _bridgeAtoB(alice, 40e18, bob);
        _relay(burnLogs);
        _assertLedger(60e18, 0, 40e18, 100e18);
        assertTrue(reg.invariantHolds());
        assertTrue(reg.cronOn());

        // Before the delay: no mint requested.
        vm.warp(block.timestamp + DELAY - 1);
        _cron();
        assertEq(sys.cbCount(), 0);

        // After the delay: exactly one mint to Unichain control.
        vm.warp(block.timestamp + 1);
        _cron();
        assertEq(sys.cbCount(), 1);
        assertEq(sys.cb(0).chainId, UNI);
        assertEq(sys.cb(0).recipient, address(b.control));
        assertGe(sys.cb(0).gasLimit, 200_000);
        assertFalse(reg.cronOn(), "cron off once queue drained");

        // Still in transit until the mint log is seen.
        _assertLedger(60e18, 0, 40e18, 100e18);
        _relay(_deliverCallbacks());
        _assertLedger(60e18, 40e18, 0, 100e18);
        assertTrue(reg.invariantHolds());
        assertEq(b.stock.rawBalanceOf(bob), 40e18);
        assertTrue(reg.acked(reg.mintCommandId(_transferId(burnLogs))));

        // Real chain supply matches the mirror.
        assertEq(a.stock.rawTotalSupply(), 60e18);
        assertEq(b.stock.rawTotalSupply(), 40e18);
    }

    function test_register_duplicateLogsIdempotent() public {
        _issue(alice, 100e18);
        Vm.Log[] memory burnLogs = _bridgeAtoB(alice, 40e18, bob);
        _relay(burnLogs);
        _relay(burnLogs); // duplicate delivery
        _assertLedger(60e18, 0, 40e18, 100e18);
        assertEq(reg.queueLength(), 1);
        vm.warp(block.timestamp + DELAY);
        _cron();
        _cron();
        assertEq(sys.cbCount(), 1, "one mint request only");
        Vm.Log[] memory mintLogs = _deliverCallbacks();
        _relay(mintLogs);
        _relay(mintLogs);
        _assertLedger(60e18, 40e18, 0, 100e18);
    }

    function test_register_duplicateIssuedSameLogCountedOnce() public {
        vm.chainId(BASE);
        vm.recordLogs();
        a.stock.issue(alice, 5e18);
        Vm.Log[] memory l = vm.getRecordedLogs();
        _relay(l);
        _relay(l);
        _assertLedger(5e18, 0, 0, 5e18);
    }

    function test_register_outOfOrderMintBeforeBurnSameFinalState() public {
        _issue(alice, 100e18);
        Vm.Log[] memory burnLogs = _bridgeAtoB(alice, 40e18, bob);
        bytes32 id = _transferId(burnLogs);
        // Deliver the mint on Unichain directly, relay its log before the burn's log.
        bytes32 cmd = reg.mintCommandId(id);
        vm.chainId(UNI);
        vm.recordLogs();
        vm.prank(proxy);
        b.control.bridgeMint(address(reg), cmd, id, bob, 40e18);
        _relay(vm.getRecordedLogs());
        assertFalse(reg.invariantHolds(), "transiently inconsistent");
        _relay(burnLogs);
        _assertLedger(60e18, 40e18, 0, 100e18);
        assertTrue(reg.invariantHolds());
        assertFalse(reg.cronOn(), "no mint scheduled for an already-minted transfer");
    }

    function test_register_missingIssuedEventFailsInvariant() public {
        vm.chainId(BASE);
        a.stock.issue(alice, 100e18); // NOT relayed: register misses it
        _relay(_bridgeAtoB(alice, 40e18, bob));
        assertFalse(reg.invariantHolds());
        assertEq(reg.supply(BASE), -40e18);
    }

    function test_register_rejectsUnknownLog() public {
        IReactive.LogRecord memory r;
        r.chainId = 1;
        r.contractAddress = address(0xdead);
        vm.chainId(LASNA);
        vm.prank(SYS);
        vm.expectRevert(KarryrRegister.UnknownLog.selector);
        reg.react(r);
        vm.expectRevert();
        reg.react(r); // not SYSTEM
    }

    /// Live probe on Lasna: a whole reaction with one callback used 97,541 gas (tx 0xee54a847...3629),
    /// so requestCallbackV_1_0 costs < 60k. Budget = register's own gas + 60k per callback.
    uint256 constant LIVE_CB_BOUND = 60_000;

    function test_register_cronBatchesAndUnderGasBudget() public {
        _issue(alice, 100e18);
        for (uint256 i; i < 10; i++) {
            _relay(_bridgeAtoB(alice, 1e18, bob));
        }
        vm.warp(block.timestamp + DELAY);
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
        assertEq(sys.lightCount(), reg.MAX_PER_TICK());
        uint256 budget = used + reg.MAX_PER_TICK() * LIVE_CB_BOUND;
        emit log_named_uint("full tick estimate", budget);
        assertLt(budget, 700_000, "react under 700k");
        assertTrue(reg.cronOn());
        _cron();
        assertEq(sys.lightCount(), 10);
        assertFalse(reg.cronOn());
    }

    function test_register_cronBatchesDeliverAll() public {
        _issue(alice, 100e18);
        for (uint256 i; i < 10; i++) {
            _relay(_bridgeAtoB(alice, 1e18, bob));
        }
        vm.warp(block.timestamp + DELAY);
        _cron();
        assertEq(sys.cbCount(), reg.MAX_PER_TICK());
        _cron();
        assertEq(sys.cbCount(), 10);
        _relay(_deliverCallbacks());
        _assertLedger(90e18, 10e18, 0, 100e18);
        assertTrue(reg.invariantHolds());
    }

    function test_register_cronResubscribesForLaterTransfer() public {
        _issue(alice, 100e18);
        _relay(_bridgeAtoB(alice, 1e18, bob));
        vm.warp(block.timestamp + DELAY);
        _cron();
        assertFalse(reg.cronOn());
        _relay(_bridgeAtoB(alice, 1e18, bob));
        assertTrue(reg.cronOn());
        assertEq(sys.unsubCount(), 1);
    }

    function _transferId(Vm.Log[] memory logs) internal view returns (bytes32) {
        bytes32 t = keccak256("BridgeBurn(bytes32,address,address,uint256,uint256,uint256,uint256)");
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(a.bridge) && logs[i].topics[0] == t) return logs[i].topics[1];
        }
        revert("no burn");
    }
}
