// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {PositionNFT} from "./PositionNFT.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {AbstractCallback} from "reactive-lib/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib/interfaces/IPayable.sol";

interface IIncomeMandates {
    function isMandated(address holder) external view returns (bool);
    function execute(uint256 ref, address holder, uint256 amount) external;
}

interface IAaveDebtIndex {
    function getReserveNormalizedVariableDebt(address asset) external view returns (uint256);
}

/// @title KarryrRateSwap — P2 fixed-rate lock: an interest-rate swap on Aave v3 USDC variable debt, as ERC-721s.
/// @notice Each swap has two positions (NFTs): token 2*id is the FIXED payer (pays fixedBps a year, receives the
///         Aave USDC variable borrow rate — a variable borrower locking a fixed rate), token 2*id+1 is the FLOATING
///         payer. Both post kUSD margin. KarryrRateAgent on Lasna is the calculation agent: every period it computes
///         the Aave variable debt index at the period end from Aave's ReserveDataUpdated events and calls settle().
///         This contract re-checks the arithmetic (fixed leg from its own terms, floating leg from the index), nets
///         the two legs, and moves the difference from the loser's margin to the winner's position owner.
///         Margin call: a loser left below `maintenance` is called; if still below it at the next settlement the
///         swap is unwound (closed early, remaining margin returned). At maturity the swap closes and margins return.
///         Positions are transferable; settlements go to whoever owns the position NFT at that time.
contract KarryrRateSwap is PositionNFT, AbstractCallback {
    using SafeERC20 for IERC20;

    uint256 public constant YEAR = 365 days;
    uint256 public constant FIXED = 0;
    uint256 public constant FLOAT = 1;
    uint8 public constant OPEN = 1; // waiting for a floating-side taker
    uint8 public constant LIVE = 2;
    uint8 public constant CLOSED = 3; // matured
    uint8 public constant UNWOUND = 4; // closed early after an unmet margin call

    struct Swap {
        uint128 notional; // kUSD base units
        uint32 fixedBps;
        uint32 period; // seconds
        uint16 periods;
        uint16 settled;
        uint8 status;
        uint64 start;
        uint128 maintenance; // per side, kUSD base units
        uint256 lastIndex; // Aave normalized variable debt (ray) at the last settlement / start
        uint128[2] margin;
        uint16[2] calledAt; // settlement number at which a margin call was made (0 = none)
    }

    IERC20 public immutable cash;
    IAaveDebtIndex public immutable aavePool;
    address public immutable usdc;
    address public immutable deployer;
    /// @notice Optional: settlements paid to a holder with a KarryrMandates mandate are routed through it
    ///         ("other income": a rate lock's net receipts follow the holder's repay / reinvest / savings split).
    IIncomeMandates public mandates;
    Swap[] internal _swaps;

    event SwapOpened(uint256 indexed id, uint256 notional, uint256 fixedBps, uint256 period, uint256 periods, uint256 maintenance);
    event SwapStarted(
        uint256 indexed id, uint256 notional, uint256 fixedBps, uint256 start, uint256 period, uint256 periods, uint256 startIndex
    );
    event Settled(
        uint256 indexed id, uint256 indexed k, uint256 indexEnd, uint256 floatingAmt, uint256 fixedAmt, int256 netToFixedPayer, uint256 paid
    );
    event MarginCall(uint256 indexed id, uint256 indexed side, uint256 k, uint256 margin, uint256 maintenance);
    event ToppedUp(uint256 indexed id, uint256 indexed side, uint256 amount, uint256 margin);
    event SwapClosed(uint256 indexed id, uint8 status, uint256 k);

    error BadTerms();
    error NotOpen();
    error NotLive();
    error WrongPeriod(uint256 expected, uint256 got);
    error TooEarly();
    error FixedLegMismatch(uint256 expected, uint256 got);
    error FloatingLegMismatch(uint256 expected, uint256 got);
    error NotDeployer();
    error MandatesAlreadySet();

    constructor(address proxy, address agent, IERC20 cash_, IAaveDebtIndex aavePool_, address usdc_)
        payable
        PositionNFT("KARRYR Rate Swap Position", "kRATE")
        AbstractCallback(IPayable(payable(proxy)), agent)
    {
        cash = cash_;
        aavePool = aavePool_;
        usdc = usdc_;
        deployer = msg.sender;
    }

    function setMandates(IIncomeMandates m) external {
        if (msg.sender != deployer) revert NotDeployer();
        if (address(mandates) != address(0)) revert MandatesAlreadySet();
        mandates = m;
    }

    /// @dev Pays a settlement to a position owner, through their mandate when they have one.
    function _payOut(uint256 ref, address to, uint256 amount) internal {
        IIncomeMandates m = mandates;
        if (address(m) != address(0) && m.isMandated(to)) {
            cash.safeTransfer(address(m), amount);
            m.execute(ref, to, amount);
        } else {
            cash.safeTransfer(to, amount);
        }
    }

    function swapCount() external view returns (uint256) {
        return _swaps.length;
    }

    function swaps(uint256 id) external view returns (Swap memory) {
        return _swaps[id];
    }

    function fixedLeg(uint256 id) public view returns (uint256) {
        Swap storage s = _swaps[id];
        return uint256(s.notional) * s.fixedBps * s.period / (10_000 * YEAR);
    }

    function floatingLeg(uint256 notional, uint256 indexFrom, uint256 indexTo) public pure returns (uint256) {
        return indexTo <= indexFrom ? 0 : notional * indexTo / indexFrom - notional;
    }

    /// @notice Fixed payer opens: posts margin, receives position 2*id.
    function open(uint256 notional, uint256 fixedBps, uint256 period, uint256 periods, uint256 maintenance, uint256 margin)
        external
        returns (uint256 id)
    {
        if (notional == 0 || period == 0 || periods == 0 || margin < maintenance) revert BadTerms();
        cash.safeTransferFrom(msg.sender, address(this), margin);
        id = _swaps.length;
        Swap storage s = _swaps.push();
        s.notional = uint128(notional);
        s.fixedBps = uint32(fixedBps);
        s.period = uint32(period);
        s.periods = uint16(periods);
        s.maintenance = uint128(maintenance);
        s.margin[FIXED] = uint128(margin);
        s.status = OPEN;
        _mint(msg.sender, 2 * id);
        emit SwapOpened(id, notional, fixedBps, period, periods, maintenance);
    }

    /// @notice Floating payer takes the other side; the swap starts now at Aave's current debt index.
    function accept(uint256 id, uint256 margin) external {
        Swap storage s = _swaps[id];
        if (s.status != OPEN) revert NotOpen();
        if (margin < s.maintenance) revert BadTerms();
        cash.safeTransferFrom(msg.sender, address(this), margin);
        s.margin[FLOAT] = uint128(margin);
        s.status = LIVE;
        s.start = uint64(block.timestamp);
        s.lastIndex = aavePool.getReserveNormalizedVariableDebt(usdc);
        _mint(msg.sender, 2 * id + 1);
        emit SwapStarted(id, s.notional, s.fixedBps, block.timestamp, s.period, s.periods, s.lastIndex);
    }

    function topUp(uint256 id, uint256 side, uint256 amount) external {
        Swap storage s = _swaps[id];
        if (s.status != LIVE) revert NotLive();
        cash.safeTransferFrom(msg.sender, address(this), amount);
        s.margin[side] += uint128(amount);
        if (s.margin[side] >= s.maintenance) s.calledAt[side] = 0;
        emit ToppedUp(id, side, amount, s.margin[side]);
    }

    /// @notice Settlement k from the calculation agent (KarryrRateAgent on Lasna).
    function settle(address rvm, uint256 id, uint256 k, uint256 indexEnd, uint256 floatingAmt, uint256 fixedAmt)
        external
        onlyServiceProvider
        onlyCallbackSender(rvm)
    {
        Swap storage s = _swaps[id];
        if (s.status != LIVE) revert NotLive();
        if (k != uint256(s.settled) + 1) revert WrongPeriod(uint256(s.settled) + 1, k);
        if (block.timestamp < uint256(s.start) + k * s.period) revert TooEarly();
        uint256 fx = fixedLeg(id);
        if (fixedAmt != fx) revert FixedLegMismatch(fx, fixedAmt);
        uint256 fl = floatingLeg(s.notional, s.lastIndex, indexEnd);
        if (floatingAmt != fl) revert FloatingLegMismatch(fl, floatingAmt);

        // an unmet margin call from the previous settlement unwinds the swap instead of settling
        for (uint256 side; side < 2; side++) {
            if (s.calledAt[side] != 0 && s.margin[side] < s.maintenance) {
                s.settled = uint16(k);
                return _close(id, UNWOUND, k);
            }
        }

        int256 net = int256(fl) - int256(fx); // > 0: floating payer owes the fixed payer
        uint256 loser = net > 0 ? FLOAT : FIXED;
        uint256 owed = net > 0 ? uint256(net) : uint256(-net);
        uint256 paid = owed > s.margin[loser] ? s.margin[loser] : owed;
        s.margin[loser] -= uint128(paid);
        s.lastIndex = indexEnd;
        s.settled = uint16(k);
        if (paid > 0) _payOut(id << 16 | k, ownerOf(2 * id + (1 - loser)), paid);
        emit Settled(id, k, indexEnd, fl, fx, net, paid);

        if (k == s.periods) return _close(id, CLOSED, k);
        if (s.margin[loser] < s.maintenance && s.calledAt[loser] == 0) {
            s.calledAt[loser] = uint16(k);
            emit MarginCall(id, loser, k, s.margin[loser], s.maintenance);
        }
    }

    function _close(uint256 id, uint8 status, uint256 k) internal {
        Swap storage s = _swaps[id];
        s.status = status;
        uint256 mf = s.margin[FIXED];
        uint256 mv = s.margin[FLOAT];
        s.margin[FIXED] = 0;
        s.margin[FLOAT] = 0;
        if (mf > 0) cash.safeTransfer(ownerOf(2 * id), mf);
        if (mv > 0) cash.safeTransfer(ownerOf(2 * id + 1), mv);
        emit SwapClosed(id, status, k);
    }
}
