// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {KarryrStock} from "../shared/KarryrStock.sol";
import {CustodyLedger} from "./CustodyLedger.sol";

interface IHeldPayout {
    function registerHeld(bytes32 key) external returns (address held);
}

/// @title KarryrClaimLink — KARRYR Rights adapter: an escrowed share gift claimed with a secret code.
/// @notice Until the gift is claimed nobody knows the recipient, so its shares are attributed to a keyless "held"
///         beneficiary derived by KarryrPayout from (this contract, giftId). Dividends on it are paid to this
///         contract and held for the gift; whoever claims receives the shares and every held dividend, and any
///         dividend paid later for that record date is forwarded to them.
///         Claiming is commit-reveal so the code cannot be front-run from the mempool: commitClaim(id,
///         keccak256(abi.encode(code, claimer))) first, then claim(id, code) in a later block.
contract KarryrClaimLink is CustodyLedger {
    using SafeERC20 for IERC20;

    struct Gift {
        address sender;
        uint128 amountRaw;
        bytes32 codeHash; // keccak256(abi.encode(code))
        address held; // beneficiary address used for attribution and entitlements
        address claimedBy;
        uint256 heldCash; // dividends received while unclaimed
        bool open;
    }

    struct Commit {
        bytes32 hash;
        uint64 blockNumber;
    }

    KarryrStock public immutable stock;
    IERC20 public immutable cash;
    IHeldPayout public immutable payout;
    Gift[] public gifts;
    mapping(address => uint256) public giftOfHeld; // held address -> giftId + 1
    mapping(uint256 => mapping(address => Commit)) public commits;

    event GiftCreated(uint256 indexed id, address indexed sender, uint256 amountRaw, address held);
    event ClaimCommitted(uint256 indexed id, address indexed claimer);
    event GiftClaimed(uint256 indexed id, address indexed claimer, uint256 amountRaw, uint256 heldCash);
    event GiftCancelled(uint256 indexed id);
    event HeldDividend(uint256 indexed id, uint256 indexed actionId, uint256 amount, address forwardedTo);

    error NotOpen();
    error BadCode();
    error NoCommit();
    error SameBlock();
    error NotSender();
    error NotPayout();
    error UnknownHeld();

    constructor(KarryrStock stock_, IERC20 cash_, IHeldPayout payout_) {
        stock = stock_;
        cash = cash_;
        payout = payout_;
    }

    function giftCount() external view returns (uint256) {
        return gifts.length;
    }

    function create(uint256 amountRaw, bytes32 codeHash) external returns (uint256 id) {
        stock.transferRawFrom(msg.sender, address(this), amountRaw);
        id = gifts.length;
        address held = payout.registerHeld(bytes32(id));
        gifts.push(Gift(msg.sender, uint128(amountRaw), codeHash, held, address(0), 0, true));
        giftOfHeld[held] = id + 1;
        _setHeld(held, amountRaw, KIND_CLAIM_LINK);
        emit GiftCreated(id, msg.sender, amountRaw, held);
    }

    function commitClaim(uint256 id, bytes32 commitment) external {
        if (!gifts[id].open) revert NotOpen();
        commits[id][msg.sender] = Commit(commitment, uint64(block.number));
        emit ClaimCommitted(id, msg.sender);
    }

    function claim(uint256 id, bytes32 code) external {
        Gift storage g = gifts[id];
        if (!g.open) revert NotOpen();
        if (keccak256(abi.encode(code)) != g.codeHash) revert BadCode();
        Commit memory c = commits[id][msg.sender];
        if (c.hash != keccak256(abi.encode(code, msg.sender))) revert NoCommit();
        if (c.blockNumber >= block.number) revert SameBlock();
        g.open = false;
        g.claimedBy = msg.sender;
        uint256 heldCash = g.heldCash;
        g.heldCash = 0;
        _setHeld(g.held, 0, KIND_CLAIM_LINK);
        stock.transferRaw(msg.sender, g.amountRaw);
        if (heldCash > 0) cash.safeTransfer(msg.sender, heldCash);
        emit GiftClaimed(id, msg.sender, g.amountRaw, heldCash);
    }

    function cancel(uint256 id) external {
        Gift storage g = gifts[id];
        if (!g.open) revert NotOpen();
        if (msg.sender != g.sender) revert NotSender();
        g.open = false;
        g.claimedBy = g.sender;
        uint256 heldCash = g.heldCash;
        g.heldCash = 0;
        _setHeld(g.held, 0, KIND_CLAIM_LINK);
        stock.transferRaw(g.sender, g.amountRaw);
        if (heldCash > 0) cash.safeTransfer(g.sender, heldCash);
        emit GiftCancelled(id);
    }

    /// @notice KarryrPayout paid `amount` kUSD here for a held beneficiary.
    function onHeldPaid(address held, uint256 actionId, uint256 amount) external {
        if (msg.sender != address(payout)) revert NotPayout();
        uint256 idp = giftOfHeld[held];
        if (idp == 0) revert UnknownHeld();
        Gift storage g = gifts[idp - 1];
        if (g.claimedBy != address(0)) {
            cash.safeTransfer(g.claimedBy, amount);
            emit HeldDividend(idp - 1, actionId, amount, g.claimedBy);
        } else {
            g.heldCash += amount;
            emit HeldDividend(idp - 1, actionId, amount, address(0));
        }
    }
}
