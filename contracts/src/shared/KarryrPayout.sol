// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {KarryrStock} from "./KarryrStock.sol";
import {KarryrBridge} from "./KarryrBridge.sol";

/// @title KarryrPayout — one chain's dividend cash and entitlements.
/// @notice The issuer pre-deposits kUSD (the reserve). A fund command from KarryrRegister earmarks exactly this
///         chain's share and sets entitlements — but only after re-verifying the Register's snapshot against this
///         chain's own records:
///           - every holder's raw amount equals KarryrStock.rawBalanceAt(holder, recordTime);
///           - the holders' sum equals KarryrStock.rawTotalSupplyAt(recordTime) (no holder missing);
///           - every in-transit credit is either not yet minted here, or minted after the record time to the same
///             recipient for the same amount.
///         Any mismatch reverts: no earmark, no Ack, the action never opens on this chain.
///         Entitlements are non-transferable records keyed by (actionId, beneficiary).
contract KarryrPayout {
    using SafeERC20 for IERC20;

    IERC20 public immutable cash;
    address public immutable control;
    KarryrStock public immutable stock;
    KarryrBridge public immutable bridge;

    struct FundData {
        uint256 actionId;
        uint64 epoch;
        uint256 recordTime;
        uint256 payTime;
        uint256 amountPerShare; // cash base units per 1e18 raw share
        address[] holders;
        uint256[] holderRaw;
        bytes32[] creditIds;
        address[] creditTo;
        uint256[] creditRaw;
    }

    struct Action {
        uint256 amount; // earmarked = sum of entitlements on this chain
        uint256 paid;
        uint256 payTime;
        uint256 supplySnapshotRaw; // record-time supply on this chain + in-transit credited here
        uint256 amountPerShare;
        bool open;
    }

    mapping(uint256 => Action) public actions;
    mapping(uint256 => mapping(address => uint256)) public entitlement;
    mapping(uint256 => mapping(address => bool)) public isPaid;
    uint256 public earmarked; // unpaid amounts across all open actions

    event Funded(uint256 indexed actionId, uint256 amount, uint64 epoch, uint256 supplySnapshotRaw);
    event EntitlementSet(uint256 indexed actionId, address indexed beneficiary, uint256 amount);
    event Paid(uint256 indexed actionId, address indexed beneficiary, uint256 amount, uint256 time);

    error NotControl();
    error InsufficientReserve(uint256 needed, uint256 free);
    error LengthMismatch();
    error HolderMismatch(address holder, uint256 claimedRaw, uint256 chainRaw);
    error SupplyMismatch(uint256 holdersRaw, uint256 chainRaw);
    error CreditMismatch(bytes32 transferId);
    error NotOpen();
    error TooEarly();

    constructor(IERC20 cash_, address control_, KarryrStock stock_, KarryrBridge bridge_) {
        cash = cash_;
        control = control_;
        stock = stock_;
        bridge = bridge_;
    }

    function freeReserve() public view returns (uint256) {
        return cash.balanceOf(address(this)) - earmarked;
    }

    /// @notice Verify, earmark and set entitlements atomically. Idempotent per actionId.
    function fundAndSet(address, bytes calldata data) external {
        if (msg.sender != control) revert NotControl();
        FundData memory f;
        (f.actionId, f.epoch, f.recordTime, f.payTime, f.amountPerShare, f.holders, f.holderRaw, f.creditIds, f.creditTo, f.creditRaw)
        = abi.decode(
            data, (uint256, uint64, uint256, uint256, uint256, address[], uint256[], bytes32[], address[], uint256[])
        );
        Action storage a = actions[f.actionId];
        if (a.open) return;
        if (f.holders.length != f.holderRaw.length) revert LengthMismatch();
        if (f.creditIds.length != f.creditTo.length || f.creditTo.length != f.creditRaw.length) {
            revert LengthMismatch();
        }

        uint256 holdersRaw = _verifyHolders(f);
        uint256 creditsRaw = _verifyCredits(f);

        uint256 sum;
        for (uint256 i; i < f.holders.length; i++) {
            sum += f.holderRaw[i] * f.amountPerShare / 1e18;
        }
        for (uint256 i; i < f.creditTo.length; i++) {
            sum += f.creditRaw[i] * f.amountPerShare / 1e18;
        }
        uint256 free = freeReserve();
        if (sum > free) revert InsufficientReserve(sum, free);

        a.amount = sum;
        a.payTime = f.payTime;
        a.supplySnapshotRaw = holdersRaw + creditsRaw;
        a.amountPerShare = f.amountPerShare;
        a.open = true;
        earmarked += sum;
        emit Funded(f.actionId, sum, f.epoch, holdersRaw + creditsRaw);

        for (uint256 i; i < f.holders.length; i++) {
            _set(f.actionId, f.holders[i], f.holderRaw[i] * f.amountPerShare / 1e18);
        }
        for (uint256 i; i < f.creditTo.length; i++) {
            _set(f.actionId, f.creditTo[i], f.creditRaw[i] * f.amountPerShare / 1e18);
        }
    }

    function _verifyHolders(FundData memory f) internal view returns (uint256 total) {
        for (uint256 i; i < f.holders.length; i++) {
            uint256 onChain = stock.rawBalanceAt(f.holders[i], f.recordTime);
            if (onChain != f.holderRaw[i]) revert HolderMismatch(f.holders[i], f.holderRaw[i], onChain);
            total += onChain;
        }
        uint256 supplyAt = stock.rawTotalSupplyAt(f.recordTime);
        if (total != supplyAt) revert SupplyMismatch(total, supplyAt);
    }

    function _verifyCredits(FundData memory f) internal view returns (uint256 total) {
        for (uint256 i; i < f.creditIds.length; i++) {
            (address to, uint128 amt, uint64 t) = bridge.mints(f.creditIds[i]);
            if (t != 0 && (t <= f.recordTime || to != f.creditTo[i] || amt != f.creditRaw[i])) {
                revert CreditMismatch(f.creditIds[i]);
            }
            total += f.creditRaw[i];
        }
    }

    function _set(uint256 actionId, address who, uint256 amt) internal {
        if (amt == 0) return;
        entitlement[actionId][who] += amt;
        emit EntitlementSet(actionId, who, amt);
    }

    function claim(uint256 actionId) external {
        _pay(actionId, msg.sender);
    }

    function pushPay(uint256 actionId, address[] calldata beneficiaries) external {
        for (uint256 i; i < beneficiaries.length; i++) {
            _pay(actionId, beneficiaries[i]);
        }
    }

    function _pay(uint256 actionId, address who) internal {
        Action storage a = actions[actionId];
        if (!a.open) revert NotOpen();
        if (block.timestamp < a.payTime) revert TooEarly();
        uint256 amt = entitlement[actionId][who];
        if (amt == 0 || isPaid[actionId][who]) return;
        isPaid[actionId][who] = true;
        a.paid += amt;
        earmarked -= amt;
        cash.safeTransfer(who, amt);
        emit Paid(actionId, who, amt, block.timestamp);
    }
}
