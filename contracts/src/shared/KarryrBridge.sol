// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {KarryrStock} from "./KarryrStock.sol";

/// @title KarryrBridge — burn here, mint on the other chain via a Reactive callback through KarryrControl.
/// @notice Delivery delay is enforced by KarryrRegister on Lasna, not here.
contract KarryrBridge {
    KarryrStock public immutable stock;
    address public immutable control;
    uint256 public immutable peerChainId;

    uint256 public nonce;
    mapping(bytes32 => bool) public minted;

    event BridgeBurn(
        bytes32 indexed transferId,
        address indexed from,
        address indexed recipient,
        uint256 amountRaw,
        uint256 srcChainId,
        uint256 dstChainId,
        uint256 burnTime
    );
    event BridgeMint(bytes32 indexed transferId, address indexed recipient, uint256 amountRaw, uint256 mintTime);

    error NotControl();
    error BadDestination();
    error ZeroAmount();
    error ZeroRecipient();

    constructor(KarryrStock stock_, address control_, uint256 peerChainId_) {
        stock = stock_;
        control = control_;
        peerChainId = peerChainId_;
    }

    function bridge(uint256 amountRaw, uint256 dstChainId, address recipient) external returns (bytes32 transferId) {
        if (dstChainId != peerChainId) revert BadDestination();
        if (amountRaw == 0) revert ZeroAmount();
        if (recipient == address(0)) revert ZeroRecipient();
        stock.burnRaw(msg.sender, amountRaw);
        transferId = keccak256(abi.encode(block.chainid, nonce++));
        emit BridgeBurn(transferId, msg.sender, recipient, amountRaw, block.chainid, dstChainId, block.timestamp);
    }

    /// @notice Idempotent per transferId: a repeated delivery is a no-op.
    function mint(address, bytes32 transferId, address recipient, uint256 amountRaw) external {
        if (msg.sender != control) revert NotControl();
        if (minted[transferId]) return;
        minted[transferId] = true;
        stock.mintRaw(recipient, amountRaw);
        emit BridgeMint(transferId, recipient, amountRaw, block.timestamp);
    }
}
