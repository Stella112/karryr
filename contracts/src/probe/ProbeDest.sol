// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib/interfaces/IPayable.sol";

/// Phase 0 probe: callback destination on Unichain Sepolia.
contract ProbeDest is AbstractCallback {
    event Pong(uint256 indexed id, address indexed rvmSender, uint256 gasLeft);

    constructor(address proxy, address reactive) payable AbstractCallback(IPayable(payable(proxy)), reactive) {}

    function pong(address rvmSender, uint256 id) external onlyServiceProvider onlyCallbackSender(rvmSender) {
        emit Pong(id, rvmSender, gasleft());
    }

    function coverDebt() external {
        _coverDebt();
    }
}
