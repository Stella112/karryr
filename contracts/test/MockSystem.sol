// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ISystemContract} from "reactive-lib/interfaces/ISystemContract.sol";

/// Test double etched at the SYSTEM address. Records subscriptions and callback requests.
contract MockSystem {
    struct Sub {
        uint256 chainId;
        address c;
        uint256 t0;
        uint256 t1;
        uint256 t2;
        uint256 t3;
    }

    Sub[] public subs;
    ISystemContract.CallbackConfiguration_V_1_0[] internal cbs;
    mapping(address => uint256) public debts;

    receive() external payable {}

    function debt(address c) external view returns (uint256) {
        return debts[c];
    }

    function subscribe(uint256 a, address b, uint256 c, uint256 d, uint256 e, uint256 f) external {
        subs.push(Sub(a, b, c, d, e, f));
    }

    function unsubscribe(uint256, address, uint256, uint256, uint256, uint256) external {}

    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 memory c) external {
        cbs.push(c);
    }

    function subCount() external view returns (uint256) {
        return subs.length;
    }

    function cbCount() external view returns (uint256) {
        return cbs.length;
    }

    function cb(uint256 i) external view returns (ISystemContract.CallbackConfiguration_V_1_0 memory) {
        return cbs[i];
    }
}
