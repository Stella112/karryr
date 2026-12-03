// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title KarryrIssuer — the issuer's corporate-action desk on Base Sepolia.
/// @notice Declarations are events only; KarryrRegister on Lasna runs the action.
contract KarryrIssuer {
    address public immutable owner;
    uint256 public nextActionId = 1;

    /// @param amountPerShare kUSD base units (6 dp) per 1e18 display share.
    event DividendDeclared(uint256 indexed actionId, uint256 amountPerShare, uint256 recordTime, uint256 payTime);
    event SplitDeclared(uint256 indexed actionId, uint256 ratioNum, uint256 ratioDen, uint256 effectiveTime);
    /// Abort is honoured by KarryrRegister only before the commit step (forward-only after).
    event SplitAborted(uint256 indexed actionId);

    error NotOwner();
    error BadTimes();
    error BadRatio();
    error NotSplit();

    mapping(uint256 => bool) public isSplit;

    constructor() {
        owner = msg.sender;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    function declareDividend(uint256 amountPerShare, uint256 recordTime, uint256 payTime)
        external
        onlyOwner
        returns (uint256 actionId)
    {
        if (recordTime <= block.timestamp || payTime < recordTime || amountPerShare == 0) revert BadTimes();
        actionId = nextActionId++;
        emit DividendDeclared(actionId, amountPerShare, recordTime, payTime);
    }

    function declareSplit(uint256 ratioNum, uint256 ratioDen, uint256 effectiveTime)
        external
        onlyOwner
        returns (uint256 actionId)
    {
        if (ratioNum == 0 || ratioDen == 0) revert BadRatio();
        if (effectiveTime <= block.timestamp) revert BadTimes();
        actionId = nextActionId++;
        isSplit[actionId] = true;
        emit SplitDeclared(actionId, ratioNum, ratioDen, effectiveTime);
    }

    function abortSplit(uint256 actionId) external onlyOwner {
        if (!isSplit[actionId]) revert NotSplit();
        emit SplitAborted(actionId);
    }
}
