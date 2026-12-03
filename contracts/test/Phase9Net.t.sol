// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test, Vm} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockSystem} from "./MockSystem.sol";
import {KUSD} from "../src/shared/KUSD.sol";
import {KarryrCashNet} from "../src/shared/KarryrCashNet.sol";
import {KarryrNetAgent} from "../src/reactive/KarryrNetAgent.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// P2 cross-chain netting: only the difference between the two directions draws on a chain's float.
contract Phase9NetTest is Test {
    address constant SYS = 0x8888888888888888888888888888888888888888;
    address constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;
    uint256 constant BASE = 84532;
    uint256 constant UNI = 1301;
    uint256 constant LASNA = 5318007;
    uint256 constant FLOAT = 1_000e6;

    MockSystem sys;
    KUSD cashA;
    KUSD cashB;
    KarryrCashNet netA;
    KarryrCashNet netB;
    KarryrNetAgent agent;
    address proxy = makeAddr("proxy");
    address issuer = makeAddr("issuer"); // funds Unichain's dividend share from Base
    address uniPayout = makeAddr("uniPayout"); // returns surplus reserve to the issuer on Base
    address uniHolder = makeAddr("uniHolder");
    uint256 cbDone;
    uint256 batch;
    bool dropUniOnce;

    function setUp() public {
        vm.etch(SYS, address(new MockSystem()).code);
        sys = MockSystem(payable(SYS));
        uint64 n = vm.getNonce(address(this));
        address agentAddr = vm.computeCreateAddress(address(this), n + 4);
        vm.chainId(BASE);
        cashA = new KUSD();
        netA = new KarryrCashNet(proxy, agentAddr, IERC20(address(cashA)), UNI);
        vm.chainId(UNI);
        cashB = new KUSD();
        netB = new KarryrCashNet(proxy, agentAddr, IERC20(address(cashB)), BASE);
        vm.chainId(LASNA);
        agent = new KarryrNetAgent(BASE, address(netA), UNI, address(netB));
        assertEq(address(agent), agentAddr);
        cashA.mint(address(netA), FLOAT);
        cashB.mint(address(netB), FLOAT);
        cashA.mint(issuer, 10_000e6);
        cashB.mint(uniPayout, 10_000e6);
        vm.prank(issuer);
        cashA.approve(address(netA), type(uint256).max);
        vm.prank(uniPayout);
        cashB.approve(address(netB), type(uint256).max);
    }

    function _react(IReactive.LogRecord memory r) internal {
        uint256 prev = block.chainid;
        vm.chainId(LASNA);
        vm.prank(SYS);
        agent.react(r);
        vm.chainId(prev);
    }

    function _relay(Vm.Log[] memory logs, uint256 chainId) internal {
        batch++;
        for (uint256 i; i < logs.length; i++) {
            address em = logs[i].emitter;
            if (em != address(netA) && em != address(netB)) continue;
            bytes32 t = logs[i].topics[0];
            if (t != keccak256("CashRequested(uint256,address,address,uint256,uint256)")
                && t != keccak256("BatchSettled(uint256,uint256,uint256,int256)")) continue;
            IReactive.LogRecord memory r;
            r.chainId = em == address(netA) ? BASE : UNI;
            if (chainId != 0) r.chainId = chainId;
            r.contractAddress = em;
            r.topic0 = uint256(t);
            if (logs[i].topics.length > 1) r.topic1 = uint256(logs[i].topics[1]);
            if (logs[i].topics.length > 2) r.topic2 = uint256(logs[i].topics[2]);
            if (logs[i].topics.length > 3) r.topic3 = uint256(logs[i].topics[3]);
            r.data = logs[i].data;
            r.txHash = uint256(keccak256(abi.encode(batch, i)));
            _react(r);
        }
    }

    function _reqA(address to, uint256 amt) internal {
        vm.chainId(BASE);
        vm.recordLogs();
        vm.prank(issuer);
        netA.request(to, amt);
        _relay(vm.getRecordedLogs(), 0);
    }

    function _reqB(address to, uint256 amt) internal {
        vm.chainId(UNI);
        vm.recordLogs();
        vm.prank(uniPayout);
        netB.request(to, amt);
        _relay(vm.getRecordedLogs(), 0);
    }

    function _cron() internal {
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        _react(r);
    }

    function _deliver() internal {
        vm.recordLogs();
        uint256 n = sys.cbCount();
        for (; cbDone < n; cbDone++) {
            ISystemContract.CallbackConfiguration_V_1_0 memory c = sys.cb(cbDone);
            bytes memory p = c.payload;
            assembly { mstore(add(p, 36), sload(agent.slot)) }
            vm.chainId(c.chainId);
            if (dropUniOnce && c.chainId == UNI) {
                dropUniOnce = false;
                continue; // lost callback
            }
            vm.prank(proxy);
            (bool ok,) = c.recipient.call{gas: c.gasLimit - 181_000}(p);
            ok; // a failed settle (e.g. float short) simply produces no BatchSettled
        }
        _relay(vm.getRecordedLogs(), 0);
    }

    function _tick() internal {
        _cron();
        _deliver();
    }

    // ------------------------------------------------------------------

    function test_net_onlyDifferenceMoves() public {
        _reqA(uniHolder, 150e6); // issuer funds 150 to Unichain
        _reqB(issuer, 100e6); // Unichain returns 100 surplus to the issuer on Base
        assertTrue(agent.cronOn());
        vm.warp(block.timestamp + 59);
        _tick();
        assertEq(agent.batchId(), 0, "window not elapsed");
        vm.warp(block.timestamp + 1);
        _tick();
        assertEq(agent.batchId(), 1);
        assertFalse(agent.batchOpen(), "both chains confirmed");
        assertEq(cashB.balanceOf(uniHolder), 150e6, "recipient on Unichain paid in full");
        assertEq(cashA.balanceOf(issuer), 10_000e6 - 150e6 + 100e6, "issuer paid back 100 on Base");
        assertEq(netA.float(), FLOAT + 50e6, "Base float +50: only the net left Base");
        assertEq(netB.float(), FLOAT - 50e6, "Unichain float -50: only the net arrived");
        assertEq(netA.escrowed() + netB.escrowed(), 0);
        assertFalse(agent.cronOn());
    }

    function test_net_oneDirection_fullAmount() public {
        _reqA(uniHolder, 200e6);
        vm.warp(block.timestamp + 60);
        _tick();
        assertEq(cashB.balanceOf(uniHolder), 200e6);
        assertEq(netA.float(), FLOAT + 200e6);
        assertEq(netB.float(), FLOAT - 200e6);
    }

    function test_net_reverseDirectionWins() public {
        _reqA(uniHolder, 30e6);
        _reqB(issuer, 80e6);
        vm.warp(block.timestamp + 60);
        _tick();
        assertEq(netA.float(), FLOAT - 50e6);
        assertEq(netB.float(), FLOAT + 50e6);
    }

    function test_floatShort_noConfirm_thenResendAfterTopUp() public {
        _reqA(uniHolder, FLOAT + 100e6); // more than Unichain's float
        vm.warp(block.timestamp + 60);
        _tick();
        assertTrue(agent.batchOpen(), "Unichain could not pay: not confirmed");
        assertTrue(agent.doneA());
        assertFalse(agent.doneB());
        assertEq(cashB.balanceOf(uniHolder), 0);
        vm.chainId(UNI);
        cashB.mint(address(netB), 500e6); // liquidity top-up
        uint256 n0 = sys.cbCount();
        vm.warp(block.timestamp + 90);
        _tick();
        assertEq(sys.cbCount(), n0 + 1, "only the unconfirmed chain is re-sent");
        assertEq(sys.cb(n0).chainId, UNI);
        assertEq(sys.cb(n0).gasLimit, 1_200_000, "1.5x gas");
        assertEq(cashB.balanceOf(uniHolder), FLOAT + 100e6);
        assertFalse(agent.batchOpen());
    }

    function test_lostCallback_resent_noDoublePay() public {
        _reqA(uniHolder, 150e6);
        _reqB(issuer, 100e6);
        dropUniOnce = true;
        vm.warp(block.timestamp + 60);
        _tick();
        assertTrue(agent.batchOpen());
        uint256 issuerBal = cashA.balanceOf(issuer);
        vm.warp(block.timestamp + 90);
        _tick();
        assertFalse(agent.batchOpen());
        assertEq(cashB.balanceOf(uniHolder), 150e6);
        assertEq(cashA.balanceOf(issuer), issuerBal, "Base was not paid twice");
        // a late duplicate of the Base settlement is a no-op
        vm.chainId(BASE);
        uint256[] memory ids = new uint256[](1);
        address[] memory tos = new address[](1);
        uint256[] memory amts = new uint256[](1);
        tos[0] = issuer;
        amts[0] = 100e6;
        vm.prank(proxy);
        netA.settle(address(agent), 1, ids, tos, amts);
        assertEq(cashA.balanceOf(issuer), issuerBal);
    }

    function test_requestsAfterBatch_goToNextBatch_andCapPerSide() public {
        for (uint256 i; i < 12; i++) {
            _reqA(address(uint160(0x7000 + i)), 1e6);
        }
        vm.warp(block.timestamp + 60);
        _tick();
        (uint256 pa,) = agent.pendingCounts();
        assertEq(pa, 2, "10 per side per batch");
        assertEq(cashB.balanceOf(address(uint160(0x7000 + 9))), 1e6);
        assertEq(cashB.balanceOf(address(uint160(0x7000 + 10))), 0);
        vm.warp(block.timestamp + 60);
        _tick();
        assertEq(agent.batchId(), 2);
        assertEq(cashB.balanceOf(address(uint160(0x7000 + 11))), 1e6);
    }

    function test_onlyAgentSettles() public {
        uint256[] memory ids;
        address[] memory tos;
        uint256[] memory amts;
        vm.chainId(BASE);
        vm.prank(proxy);
        vm.expectRevert();
        netA.settle(address(0xBAD), 1, ids, tos, amts);
        vm.expectRevert();
        netA.settle(address(agent), 1, ids, tos, amts); // not via the proxy
    }

    function test_gas_batchCloseUnderBudget() public {
        uint256 per = agent.MAX_PER_SIDE();
        for (uint256 i; i < per; i++) {
            _reqA(address(uint160(0x8000 + i)), 1e6);
            _reqB(address(uint160(0x9000 + i)), 1e6);
        }
        vm.warp(block.timestamp + 60);
        sys.setLight(true);
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        vm.chainId(LASNA);
        vm.prank(SYS);
        uint256 g = gasleft();
        agent.react(r);
        uint256 used = g - gasleft();
        emit log_named_uint("net agent batch close (full both sides) estimate", used + 2 * 60_000);
        assertLt(used + 2 * 60_000, 700_000);
    }
}
