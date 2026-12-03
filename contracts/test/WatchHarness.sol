// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {Harness} from "./Harness.sol";
import {KarryrWatchdog} from "../src/reactive/KarryrWatchdog.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";
import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// Harness + KarryrWatchdog wired in, callback failure injection (starve with 50k gas) and a full network tick.
abstract contract WatchHarness is Harness {
    KarryrWatchdog wd;

    // failure injection: the next `dropLeft` callbacks matching (dropChain, dropSel) are delivered with 50k gas
    uint256 dropChain;
    bytes4 dropSel;
    uint256 dropLeft;
    uint256 dropped;

    bytes4 constant SEL_FUND = bytes4(keccak256("dividendFund(address,bytes32,bytes)"));
    bytes4 constant SEL_MINT = bytes4(keccak256("bridgeMint(address,bytes32,bytes32,address,uint256)"));
    bytes4 constant SEL_PAY = bytes4(keccak256("dividendPay(address,bytes32,uint256)"));

    function setUp() public virtual override {
        super.setUp();
        vm.chainId(LASNA);
        wd = new KarryrWatchdog(address(reg), BASE, address(a.control), UNI, address(b.control));
        reg.setWatchdog(address(wd));
        chainOf[address(reg)] = LASNA;
        extraReactives.push(address(wd));
    }

    function _drop(uint256 chainId, bytes4 sel, uint256 n) internal {
        dropChain = chainId;
        dropSel = sel;
        dropLeft = n;
    }

    function _wdCron() internal {
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = CRON_EMITTER;
        r.topic0 = CRON10;
        r.topic1 = ++cronBlock;
        _reactTo(address(wd), r);
    }

    /// One network tick: Register cron, Watchdog cron (if subscribed), relay Lasna events, deliver callbacks.
    function _tick() internal {
        vm.recordLogs();
        _cron();
        if (wd.cronOn()) _wdCron();
        _relay(vm.getRecordedLogs());
        _relay(_deliver());
    }

    function _deliver() internal returns (Vm.Log[] memory logs) {
        vm.recordLogs();
        uint256 n = sys.cbCount();
        for (; cbDone < n; cbDone++) {
            ISystemContract.CallbackConfiguration_V_1_0 memory c = sys.cb(cbDone);
            bytes memory p = c.payload;
            assembly { mstore(add(p, 36), sload(reg.slot)) }
            vm.chainId(c.chainId);
            vm.prank(proxy);
            if (dropLeft > 0 && c.chainId == dropChain && bytes4(p) == dropSel) {
                dropLeft--;
                dropped++;
                (bool bad,) = c.recipient.call{gas: 50_000}(p); // starved: the command reverts, no Ack
                assertFalse(bad, "starved callback should fail");
                continue;
            }
            (bool ok,) = c.recipient.call{gas: c.gasLimit - PROXY_OVERHEAD}(p);
            assertTrue(ok, "callback failed");
        }
        logs = vm.getRecordedLogs();
    }

    /// gas limit of the first callback with selector `sel` requested at or after index `from` (0 if none)
    function _gasOf(bytes4 sel, uint256 from) internal view returns (uint64) {
        for (uint256 i = from; i < sys.cbCount(); i++) {
            if (bytes4(sys.cb(i).payload) == sel) return sys.cb(i).gasLimit;
        }
        return 0;
    }

    function _countSel(bytes4 sel, uint256 from) internal view returns (uint256 n) {
        for (uint256 i = from; i < sys.cbCount(); i++) {
            if (bytes4(sys.cb(i).payload) == sel) n++;
        }
    }

}
