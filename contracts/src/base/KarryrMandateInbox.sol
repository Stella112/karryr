// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib/interfaces/IPayable.sol";

interface IMandateExec {
    function execute(uint256 ref, address holder, uint256 amount) external;
}

/// @title KarryrMandateInbox — the destination side of a cross-chain mandate (see KarryrMandateRelay).
/// @notice Holds a pre-funded kUSD float on the mandate's chain. On the agent's execute() it hands `amount` to
///         KarryrMandates (registered as an income source) which repays Aave / reinvests / saves per the holder's
///         mandate (EXECUTED). Each reference executes at most once and never after void(): void is how the agent
///         makes a cancellation on the source chain safe.
contract KarryrMandateInbox is AbstractCallback {
    using SafeERC20 for IERC20;

    uint8 public constant EXECUTED = 1;
    uint8 public constant VOIDED = 2;

    IERC20 public immutable cash;
    IMandateExec public immutable mandates;
    mapping(bytes32 => uint8) public status;

    event Executed(bytes32 indexed ref, address indexed holder, uint256 amount);
    event Voided(bytes32 indexed ref);

    error InsufficientFloat(uint256 needed, uint256 available);

    constructor(address proxy, address agent, IERC20 cash_, IMandateExec mandates_)
        payable
        AbstractCallback(IPayable(payable(proxy)), agent)
    {
        cash = cash_;
        mandates = mandates_;
    }

    function execute(address rvm, bytes32 ref, address holder, uint256 amount)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        uint8 s = status[ref];
        if (s == EXECUTED) {
            emit Executed(ref, holder, amount); // re-confirm so a lost confirmation converges
            return;
        }
        if (s == VOIDED) return;
        uint256 f = cash.balanceOf(address(this));
        if (f < amount) revert InsufficientFloat(amount, f);
        status[ref] = EXECUTED;
        cash.safeTransfer(address(mandates), amount);
        mandates.execute(uint256(ref), holder, amount);
        emit Executed(ref, holder, amount);
    }

    function void(address rvm, bytes32 ref) external onlyServiceProvider onlyCallbackSender(rvm) {
        if (status[ref] == EXECUTED) {
            emit Executed(ref, address(0), 0); // too late to void: tell the agent it executed
            return;
        }
        status[ref] = VOIDED;
        emit Voided(ref);
    }

    function coverDebt() external {
        _coverDebt();
    }
}
