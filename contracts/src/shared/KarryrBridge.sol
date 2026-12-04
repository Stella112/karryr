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
    struct MintRec {
        address recipient;
        uint128 amountRaw;
        uint64 time;
    }

    /// @notice Delivered mints, readable by KarryrPayout to re-verify in-transit credits on this chain.
    mapping(bytes32 => MintRec) public mints;

    struct BurnRec {
        address from;
        address recipient;
        uint128 amountRaw;
        uint64 time;
    }

    /// @notice Burns made here, kept so a burn the Register missed can be re-emitted (replayBurn).
    mapping(bytes32 => BurnRec) public burns;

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
    error UnknownTransfer();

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
        burns[transferId] = BurnRec(msg.sender, recipient, uint128(amountRaw), uint64(block.timestamp));
        emit BridgeBurn(transferId, msg.sender, recipient, amountRaw, block.chainid, dstChainId, block.timestamp);
    }

    /// @notice Permissionless recovery: re-emit a stored burn exactly as it was (original time). Reactive drops events
    ///         while a reactive contract is out of funds; KarryrRegister handles BridgeBurn idempotently per transferId,
    ///         so a replay of a burn it already saw is a no-op and a replay of a missed one catches it up.
    function replayBurn(bytes32 transferId) external {
        BurnRec memory b = burns[transferId];
        if (b.time == 0) revert UnknownTransfer();
        emit BridgeBurn(transferId, b.from, b.recipient, b.amountRaw, block.chainid, peerChainId, b.time);
    }

    /// @notice Permissionless recovery: re-emit a delivered mint exactly as it was (original time).
    function replayMint(bytes32 transferId) external {
        MintRec memory m = mints[transferId];
        if (m.time == 0) revert UnknownTransfer();
        emit BridgeMint(transferId, m.recipient, m.amountRaw, m.time);
    }

    function minted(bytes32 transferId) external view returns (bool) {
        return mints[transferId].time != 0;
    }

    /// @notice Idempotent per transferId: a repeated delivery is a no-op.
    function mint(address, bytes32 transferId, address recipient, uint256 amountRaw) external {
        if (msg.sender != control) revert NotControl();
        if (mints[transferId].time != 0) return;
        mints[transferId] = MintRec(recipient, uint128(amountRaw), uint64(block.timestamp));
        stock.mintRaw(recipient, amountRaw);
        emit BridgeMint(transferId, recipient, amountRaw, block.timestamp);
    }
}
