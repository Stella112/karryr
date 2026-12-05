// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {KarryrStock} from "./KarryrStock.sol";
import {KarryrBridge} from "./KarryrBridge.sol";
import {ICustody} from "../interfaces/ICustody.sol";

interface IMandateRelay {
    function remote(address holder) external view returns (bool);
    function reserve(uint256 actionId, address holder, uint256 amount) external returns (bytes32);
}

interface IHeldCustodian {
    function onHeldPaid(address held, uint256 actionId, uint256 amount) external;
}

interface IMandates {
    function isMandated(address holder) external view returns (bool);
    function execute(uint256 actionId, address holder, uint256 amount) external;
}

interface IGuardGate {
    function frozen() external view returns (bool);
}

/// @title KarryrPayout — one chain's dividend cash and entitlements.
/// @notice The issuer pre-deposits kUSD (the reserve). A fund command from KarryrRegister earmarks exactly this
///         chain's share and sets entitlements — but only after re-verifying the Register's snapshot against this
///         chain's own records:
///           - a direct entry (holder == beneficiary) equals KarryrStock.rawBalanceAt(holder, recordTime);
///           - a custody entry (holder = custodian, beneficiary = depositor) equals
///             ICustody(holder).custodyRawAt(beneficiary, recordTime); a custodian's entries are grouped, their sum
///             is <= the custodian's own record-time balance, and the remainder is the custodian's withheld amount;
///           - sum(direct) + sum(custodian balances) == rawTotalSupplyAt(recordTime) (no holder missing);
///           - every in-transit credit is either not yet minted here, or minted after the record time to the same
///             recipient for the same amount.
///         Any mismatch reverts: no earmark, no Ack, the action never opens on this chain.
///         A custodian itself never receives an entitlement (KARRYR Rights). Withheld amounts stay in the reserve.
///         Entitlements are non-transferable records keyed by (actionId, beneficiary).
///         Paying a holder with a KarryrMandates mandate hands the cash to Mandates (Paid still names the holder).
///         payAll(actionId) is called by KarryrControl when KarryrRegister's pay-time command arrives: no keeper.
///         KARRYR Claims: an entitlement is a non-transferable record keyed by (actionId, beneficiary) on this chain
///         (claimOf adds the chainId). Selling shares after the record time does not change it.
///         Held beneficiaries: a custodian (e.g. KarryrClaimLink) can register keyless addresses derived from
///         (custodian, key); their payments go to that custodian, which holds them for the eventual owner.
contract KarryrPayout {
    using SafeERC20 for IERC20;

    IERC20 public immutable cash;
    address public immutable control;
    KarryrStock public immutable stock;
    KarryrBridge public immutable bridge;
    address public immutable owner;
    IMandates public mandates; // set once; zero on chains without mandates
    IMandateRelay public relay; // set once; cross-chain mandates (reserve here, execute on another chain)
    /// @notice KARRYR Claims: a beneficiary may name an authorized payout destination for their claims.
    mapping(address => address) public payTo;

    struct FundData {
        uint256 actionId;
        uint64 epoch;
        uint256 recordTime;
        uint256 payTime;
        uint256 amountPerShare; // cash base units per 1e18 raw share
        address[] holder;
        address[] ben;
        uint256[] raw;
        uint256 withheldRaw;
        bytes32[] creditIds;
        address[] creditTo;
        uint256[] creditRaw;
    }

    struct Action {
        uint256 amount; // earmarked = sum of entitlements on this chain
        uint256 paid;
        uint256 payTime;
        uint256 supplySnapshotRaw; // record-time supply on this chain + in-transit credited here
        uint256 withheldRaw;
        uint256 amountPerShare;
        bool open;
    }

    mapping(uint256 => Action) public actions;
    mapping(uint256 => mapping(address => uint256)) public entitlement;
    mapping(uint256 => mapping(address => bool)) public isPaid;
    uint256 public earmarked; // unpaid amounts across all open actions
    mapping(uint256 => address[]) internal _bens;
    mapping(address => address) public heldBy; // keyless held beneficiary -> custodian that holds its payments
    /// @notice KARRYR Guard: while this gate is frozen (a drain was seen on some chain) no payment leaves. Set once.
    IGuardGate public gate;

    event Funded(uint256 indexed actionId, uint256 amount, uint64 epoch, uint256 supplySnapshotRaw);
    event EntitlementSet(uint256 indexed actionId, address indexed beneficiary, uint256 amount);
    event Withheld(uint256 indexed actionId, uint256 withheldRaw);
    event Paid(uint256 indexed actionId, address indexed beneficiary, uint256 amount, uint256 time);
    event PayToSet(address indexed beneficiary, address indexed destination);
    /// @notice Settlement conservation, emitted on every payment: allocated = paid + reserved (earmarked, unpaid).
    event SettlementBalance(uint256 indexed actionId, uint256 allocated, uint256 paid, uint256 outstanding);
    event HeldRegistered(address indexed held, address indexed custodian, bytes32 key);

    error NotControl();
    error InsufficientReserve(uint256 needed, uint256 free);
    error LengthMismatch();
    error HolderMismatch(address holder, uint256 claimedRaw, uint256 chainRaw);
    error CustodyMismatch(address custodian, address beneficiary, uint256 claimedRaw, uint256 chainRaw);
    error CustodyExceedsBalance(address custodian, uint256 attributedRaw, uint256 balanceRaw);
    error WithheldMismatch(uint256 claimedRaw, uint256 chainRaw);
    error SupplyMismatch(uint256 holdersRaw, uint256 chainRaw);
    error CreditMismatch(bytes32 transferId);
    error NotOpen();
    error TooEarly();
    error NotOwner();
    error AlreadySet();
    error Frozen();

    constructor(IERC20 cash_, address control_, KarryrStock stock_, KarryrBridge bridge_) {
        cash = cash_;
        control = control_;
        stock = stock_;
        bridge = bridge_;
        owner = msg.sender;
    }

    function setGate(IGuardGate g) external {
        if (msg.sender != owner) revert NotOwner();
        if (address(gate) != address(0)) revert AlreadySet();
        gate = g;
    }

    function setRelay(IMandateRelay r) external {
        if (msg.sender != owner) revert NotOwner();
        if (address(relay) != address(0)) revert AlreadySet();
        relay = r;
    }

    /// @notice Set (or clear with address(0)) where your claims are paid. Applies to payments made after the call.
    function setPayTo(address destination) external {
        payTo[msg.sender] = destination;
        emit PayToSet(msg.sender, destination);
    }

    /// @notice Settlement conservation for an action: allocated == paid + outstanding, and the reserve covers it.
    function settlement(uint256 actionId)
        external
        view
        returns (uint256 allocated, uint256 paid, uint256 outstanding, bool conserved)
    {
        Action storage a = actions[actionId];
        allocated = a.amount;
        paid = a.paid;
        outstanding = a.amount - a.paid;
        conserved = paid + outstanding == allocated && cash.balanceOf(address(this)) >= earmarked;
    }

    /// @notice Permissionless: re-announces the cumulative settlement so a Register that missed events can catch up.
    function syncPaid(uint256 actionId) external {
        Action storage a = actions[actionId];
        emit SettlementBalance(actionId, a.amount, a.paid, a.amount - a.paid);
    }

    function setMandates(IMandates m) external {
        if (msg.sender != owner) revert NotOwner();
        if (address(mandates) != address(0)) revert AlreadySet();
        mandates = m;
    }

    function heldAddress(address custodian, bytes32 key) public pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encode("KARRYR-HELD", custodian, key)))));
    }

    /// @notice A custodian registers a keyless beneficiary derived from itself, so nobody else can claim it.
    function registerHeld(bytes32 key) external returns (address held) {
        held = heldAddress(msg.sender, key);
        if (heldBy[held] != address(0)) revert AlreadySet();
        heldBy[held] = msg.sender;
        emit HeldRegistered(held, msg.sender, key);
    }

    /// @notice KARRYR Claims record for (actionId, beneficiary, this chain).
    function claimOf(uint256 actionId, address beneficiary)
        external
        view
        returns (uint256 chainId, uint256 amount, bool paid)
    {
        return (block.chainid, entitlement[actionId][beneficiary], isPaid[actionId][beneficiary]);
    }

    function beneficiaries(uint256 actionId) external view returns (address[] memory) {
        return _bens[actionId];
    }

    function freeReserve() public view returns (uint256) {
        return cash.balanceOf(address(this)) - earmarked;
    }

    function _decode(bytes calldata data) internal pure returns (FundData memory f) {
        (
            f.actionId,
            f.epoch,
            f.recordTime,
            f.payTime,
            f.amountPerShare,
            f.holder,
            f.ben,
            f.raw,
            f.withheldRaw,
            f.creditIds,
            f.creditTo,
            f.creditRaw
        ) = abi.decode(
            data,
            (
                uint256,
                uint64,
                uint256,
                uint256,
                uint256,
                address[],
                address[],
                uint256[],
                uint256,
                bytes32[],
                address[],
                uint256[]
            )
        );
    }

    /// @notice Verify, earmark and set entitlements atomically. Idempotent per actionId.
    function fundAndSet(address, bytes calldata data) external {
        if (msg.sender != control) revert NotControl();
        FundData memory f = _decode(data);
        Action storage a = actions[f.actionId];
        if (a.open) return;
        if (f.holder.length != f.ben.length || f.ben.length != f.raw.length) revert LengthMismatch();
        if (f.creditIds.length != f.creditTo.length || f.creditTo.length != f.creditRaw.length) {
            revert LengthMismatch();
        }

        uint256 onChainRaw = _verifyEntries(f);
        uint256 creditsRaw = _verifyCredits(f);

        uint256 sum;
        for (uint256 i; i < f.raw.length; i++) {
            sum += f.raw[i] * f.amountPerShare / 1e18;
        }
        for (uint256 i; i < f.creditRaw.length; i++) {
            sum += f.creditRaw[i] * f.amountPerShare / 1e18;
        }
        uint256 free = freeReserve();
        if (sum > free) revert InsufficientReserve(sum, free);

        a.amount = sum;
        a.payTime = f.payTime;
        a.supplySnapshotRaw = onChainRaw + creditsRaw;
        a.withheldRaw = f.withheldRaw;
        a.amountPerShare = f.amountPerShare;
        a.open = true;
        earmarked += sum;
        emit Funded(f.actionId, sum, f.epoch, onChainRaw + creditsRaw);
        if (f.withheldRaw > 0) emit Withheld(f.actionId, f.withheldRaw);

        for (uint256 i; i < f.ben.length; i++) {
            _set(f.actionId, f.ben[i], f.raw[i] * f.amountPerShare / 1e18);
        }
        for (uint256 i; i < f.creditTo.length; i++) {
            _set(f.actionId, f.creditTo[i], f.creditRaw[i] * f.amountPerShare / 1e18);
        }
    }

    /// @return total raw accounted on this chain at the record time (direct + full custodian balances)
    function _verifyEntries(FundData memory f) internal view returns (uint256 total) {
        uint256 withheld;
        uint256 n = f.holder.length;
        uint256 i;
        while (i < n) {
            address h = f.holder[i];
            if (f.ben[i] == h) {
                uint256 onChain = stock.rawBalanceAt(h, f.recordTime);
                if (onChain != f.raw[i]) revert HolderMismatch(h, f.raw[i], onChain);
                total += onChain;
                i++;
                continue;
            }
            // custodian group
            uint256 attributed;
            while (i < n && f.holder[i] == h && f.ben[i] != h) {
                uint256 c = ICustody(h).custodyRawAt(f.ben[i], f.recordTime);
                if (c != f.raw[i]) revert CustodyMismatch(h, f.ben[i], f.raw[i], c);
                attributed += c;
                i++;
            }
            uint256 bal = stock.rawBalanceAt(h, f.recordTime);
            if (attributed > bal) revert CustodyExceedsBalance(h, attributed, bal);
            withheld += bal - attributed;
            total += bal;
        }
        if (withheld != f.withheldRaw) revert WithheldMismatch(f.withheldRaw, withheld);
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
        if (amt == 0 || who == address(0)) return;
        if (entitlement[actionId][who] == 0) _bens[actionId].push(who);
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

    /// @notice Pay every beneficiary of an action (already-paid ones are skipped). Control only.
    function payAll(uint256 actionId) external {
        if (msg.sender != control) revert NotControl();
        address[] storage b = _bens[actionId];
        for (uint256 i; i < b.length; i++) {
            _pay(actionId, b[i]);
        }
    }

    function _pay(uint256 actionId, address who) internal {
        Action storage a = actions[actionId];
        if (!a.open) revert NotOpen();
        if (block.timestamp < a.payTime) revert TooEarly();
        IGuardGate g = gate;
        if (address(g) != address(0) && g.frozen()) revert Frozen();
        uint256 amt = entitlement[actionId][who];
        if (amt == 0 || isPaid[actionId][who]) return;
        isPaid[actionId][who] = true;
        a.paid += amt;
        earmarked -= amt;
        IMandates m = mandates;
        IMandateRelay rl = relay;
        address custodian = heldBy[who];
        // announced before the cash moves: KarryrGuard explains each outflow by the Paid just before it in the same tx
        emit Paid(actionId, who, amt, block.timestamp);
        if (custodian != address(0)) {
            cash.safeTransfer(custodian, amt);
            IHeldCustodian(custodian).onHeldPaid(who, actionId, amt);
        } else if (address(rl) != address(0) && rl.remote(who)) {
            cash.safeTransfer(address(rl), amt); // RESERVED: executed on the mandate's chain, or refunded here
            rl.reserve(actionId, who, amt);
        } else if (address(m) != address(0) && m.isMandated(who)) {
            cash.safeTransfer(address(m), amt);
            m.execute(actionId, who, amt);
        } else {
            address dest = payTo[who];
            cash.safeTransfer(dest == address(0) ? who : dest, amt);
        }
        emit SettlementBalance(actionId, a.amount, a.paid, a.amount - a.paid);
    }
}
