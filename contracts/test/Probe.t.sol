// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {MockSystem} from "./MockSystem.sol";
import {ProbeReactive} from "../src/probe/ProbeReactive.sol";
import {ProbeDest} from "../src/probe/ProbeDest.sol";
import {IReactive} from "reactive-lib/interfaces/IReactive.sol";
import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";

contract ProbeTest is Test {
    address constant SYS = 0x8888888888888888888888888888888888888888;
    uint256 constant REACTIVE_IGNORE = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;
    MockSystem sys;
    ProbeReactive r;
    ProbeDest dest;
    address origin = address(0xBA5E);
    address proxy = address(0x9409);

    function setUp() public {
        vm.etch(SYS, address(new MockSystem()).code);
        sys = MockSystem(payable(SYS));
        // Mirror the live deploy order: precompute the reactive address, deploy dest with it.
        address predicted = vm.computeCreateAddress(address(this), vm.getNonce(address(this)) + 1);
        dest = new ProbeDest(proxy, predicted);
        r = new ProbeReactive(84532, origin, 1301, address(dest));
        assertEq(address(r), predicted);
    }

    function _log(uint256 id, uint256 mode, uint256 gas) internal view returns (IReactive.LogRecord memory l) {
        l.chainId = 84532;
        l.contractAddress = origin;
        l.topic0 = r.PING_TOPIC();
        l.topic1 = id;
        l.topic2 = mode;
        l.topic3 = gas;
        l.txHash = 0xabc;
    }

    function test_subscribesWithIgnore() public view {
        assertEq(sys.subCount(), 1);
        (uint256 c, address a, uint256 t0, uint256 t1, uint256 t2, uint256 t3) = sys.subs(0);
        assertEq(c, 84532);
        assertEq(a, origin);
        assertEq(t0, uint256(keccak256("Ping(uint256,uint256,uint256)")));
        assertEq(t1, REACTIVE_IGNORE);
        assertEq(t2, REACTIVE_IGNORE);
        assertEq(t3, REACTIVE_IGNORE);
    }

    function test_reactRequestsDestCallback() public {
        IReactive.LogRecord memory l = _log(7, 0, 250_000);
        vm.prank(SYS);
        r.react(l);
        assertEq(sys.cbCount(), 1);
        assertEq(sys.cb(0).chainId, 1301);
        assertEq(sys.cb(0).recipient, address(dest));
        assertEq(sys.cb(0).gasLimit, 250_000);
        assertEq(sys.cb(0).payload, abi.encodeWithSignature("pong(address,uint256)", address(0), uint256(7)));
    }

    function test_reactSelfMode() public {
        IReactive.LogRecord memory l = _log(8, 1, 200_000);
        vm.prank(SYS);
        r.react(l);
        assertEq(sys.cb(0).chainId, block.chainid);
        assertEq(sys.cb(0).recipient, address(r));
    }

    function test_reactOnlySystem() public {
        IReactive.LogRecord memory l = _log(1, 0, 200_000);
        vm.expectRevert();
        r.react(l);
    }

    function test_reactRejectsForeignLog() public {
        IReactive.LogRecord memory l = _log(1, 0, 200_000);
        l.contractAddress = address(0xBAD);
        vm.prank(SYS);
        vm.expectRevert(bytes("bad log"));
        r.react(l);
    }

    function test_destGuards() public {
        vm.prank(proxy);
        dest.pong(address(r), 1);

        vm.prank(proxy);
        vm.expectRevert(abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, address(0xdead), address(r)));
        dest.pong(address(0xdead), 1);

        vm.expectRevert();
        dest.pong(address(r), 1);
    }

    function test_reactGasUnderBudget() public {
        IReactive.LogRecord memory l = _log(9, 0, 200_000);
        vm.prank(SYS);
        uint256 g = gasleft();
        r.react(l);
        assertLt(g - gasleft(), 700_000);
    }
}
