// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test, Vm} from "forge-std/Test.sol";
import {MockSystem} from "./MockSystem.sol";
import {KarryrStock} from "../src/shared/KarryrStock.sol";
import {KarryrBridge} from "../src/shared/KarryrBridge.sol";
import {KarryrControl} from "../src/shared/KarryrControl.sol";
import {KarryrRegister} from "../src/reactive/KarryrRegister.sol";
import {KarryrPayout} from "../src/shared/KarryrPayout.sol";
import {KarryrIssuer} from "../src/base/KarryrIssuer.sol";
import {KUSD} from "../src/shared/KUSD.sol";
import {KarryrLending} from "../src/shared/KarryrLending.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";
import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";


/// Two-chain harness in one EVM: vm.chainId switches the "current chain", logs are relayed to react()
/// through the mock SYSTEM, and requested callbacks are executed as the proxy with the rvm id injected.
abstract contract Harness is Test {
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
        KUSD cash;
        KarryrPayout payout;
        KarryrLending lending;
    }

    KarryrIssuer issuer;
    uint256 constant RESERVE = 1_000_000e6;

    Side a; // Base
    Side b; // Unichain
    mapping(address => uint256) chainOf;
    uint256 cbDone;
    /// Measured live on Unichain Sepolia: a 300k-limit callback tx forwarded ~119k to the recipient.
    uint256 constant PROXY_OVERHEAD = 181_000;
    uint256 cronBlock;

    function setUp() public virtual {
        vm.etch(SYS, address(new MockSystem()).code);
        sys = MockSystem(payable(SYS));
        vm.warp(1_000_000);

        // Precompute the register address: in Foundry the test contract nonce bumps on CREATEs and calls
        // (2 sides x (6 creates + 2 calls) + issuer = 17).
        uint64 n0 = vm.getNonce(address(this));
        address predicted = vm.computeCreateAddress(address(this), n0 + 17);
        a = _deploySide(BASE, UNI, predicted);
        b = _deploySide(UNI, BASE, predicted);
        vm.chainId(BASE);
        issuer = new KarryrIssuer();
        chainOf[address(issuer)] = BASE;
        vm.chainId(LASNA);
        reg = new KarryrRegister(
            BASE,
            KarryrRegister.ChainCfg(address(a.stock), address(a.bridge), address(a.control), address(a.payout), address(a.lending)),
            UNI,
            KarryrRegister.ChainCfg(address(b.stock), address(b.bridge), address(b.control), address(b.payout), address(b.lending)),
            address(issuer),
            DELAY
        );
        assertEq(address(reg), predicted, "register address prediction");
        a.cash.mint(address(a.payout), RESERVE);
        b.cash.mint(address(b.payout), RESERVE);
        a.cash.mint(address(a.lending), RESERVE);
        b.cash.mint(address(b.lending), RESERVE);
    }

    function _deploySide(uint256 chainId, uint256 peer, address register) internal returns (Side memory s) {
        vm.chainId(chainId);
        s.control = new KarryrControl(proxy, register);
        s.stock = new KarryrStock("KARRYR Apple", "kAAPL", address(s.control));
        s.bridge = new KarryrBridge(s.stock, address(s.control), peer);
        s.cash = new KUSD();
        s.payout = new KarryrPayout(IERC20(address(s.cash)), address(s.control), s.stock, s.bridge);
        s.lending = new KarryrLending(s.stock, IERC20(address(s.cash)), 100e6); // $100 per share
        chainOf[address(s.lending)] = chainId;
        s.stock.setBridge(address(s.bridge));
        s.control.setTargets(s.bridge, s.payout);
        chainOf[address(s.payout)] = chainId;
        chainOf[address(s.stock)] = chainId;
        chainOf[address(s.bridge)] = chainId;
        chainOf[address(s.control)] = chainId;
    }

    // ------------------------------------------------------------------ harness

    function _relay(Vm.Log[] memory logs) internal {
        _relayAs(logs, relayBatch++);
    }

    /// Re-deliver the batch just relayed, with the same tx hashes (a true duplicate delivery).
    function _relayDup(Vm.Log[] memory logs) internal {
        _relayAs(logs, relayBatch - 1);
    }

    function _relayAs(Vm.Log[] memory logs, uint256 batch) internal virtual {
        for (uint256 i; i < logs.length; i++) {
            uint256 cid = chainOf[logs[i].emitter];
            if (cid == 0) continue;
            IReactive.LogRecord memory r = _toRecord(logs[i], cid, i);
            r.txHash = uint256(keccak256(abi.encode(logs[i].emitter, logs[i].data, i, batch)));
            if (_subscribedBy(address(reg), cid, logs[i].emitter, r.topic0)) _react(r);
            for (uint256 k; k < extraReactives.length; k++) {
                if (_subscribedBy(extraReactives[k], cid, logs[i].emitter, r.topic0)) _reactTo(extraReactives[k], r);
            }
        }
    }

    /// Distinguishes identical logs from different transactions (real txs have distinct hashes).
    uint256 relayBatch;

    /// Other reactive contracts (e.g. KarryrWatchdog) that receive logs matching their own subscriptions.
    address[] extraReactives;

    function _subscribedBy(address who, uint256 cid, address c, uint256 t0) internal view returns (bool) {
        uint256 n = sys.subCount();
        for (uint256 i; i < n; i++) {
            (uint256 sc, address sa, uint256 st0,,,) = sys.subs(i);
            if (sc == cid && sa == c && st0 == t0 && sys.subBy(i) == who) return true;
        }
        return false;
    }

    function _reactTo(address target, IReactive.LogRecord memory r) internal {
        uint256 prev = block.chainid;
        vm.chainId(LASNA);
        vm.prank(SYS);
        IReactive(payable(target)).react(r);
        vm.chainId(prev);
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
            (bool ok,) = c.recipient.call{gas: c.gasLimit - PROXY_OVERHEAD}(p);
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
}
