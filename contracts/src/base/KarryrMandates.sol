// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IAavePool} from "../interfaces/IAavePool.sol";
import {KarryrUsdRouter} from "./KarryrUsdRouter.sol";

interface IReinvestPool {
    function stock() external view returns (IERC20);
    function swapCashForShares(uint256 cashIn, uint256 minShares) external returns (uint256);
}

/// @title KarryrMandates — standing instructions for a holder's dividends (Base Sepolia).
/// @notice setMandate(repayBps, reinvestBps, savingsBps, savingsTo), sum = 10,000. When KarryrPayout pays a
///         mandated holder it hands the cash here and calls execute():
///           - repay: kUSD → Aave test USDC through the pre-funded router, then IPool.repay(usdc, amt, 2, holder);
///             if Aave repays less than asked (debt smaller), the leftover USDC goes to the holder;
///           - reinvest: buy kAAPL from the demo KarryrPool with that share and send it to the holder;
///           - savings: kUSD sent to savingsTo.
///         Each bucket is floor(amount × bps / 10,000); the rounding residual goes to the holder's wallet and is
///         reported in MandateExecuted. If the repay leg fails (no debt, router float short, Aave paused) the whole
///         leg is rolled back and its kUSD goes to the holder's wallet (MandateRepayFailed); likewise a failed
///         reinvest (pool paused during a split, no liquidity) sends that kUSD to the wallet (MandateReinvestFailed).
///         The reinvest swap takes the pool price with no minimum (DEMO pool, single LP). execute never reverts
///         on a holder's account, so one holder cannot block a batch payout.
contract KarryrMandates {
    using SafeERC20 for IERC20;

    uint256 public constant BPS = 10_000;
    uint256 public constant VARIABLE = 2;

    struct Mandate {
        uint16 repayBps;
        uint16 reinvestBps;
        uint16 savingsBps;
        address savingsTo;
        bool on;
    }

    IERC20 public immutable kusd;
    IERC20 public immutable usdc;
    IAavePool public immutable pool;
    KarryrUsdRouter public immutable router;
    IReinvestPool public immutable reinvestPool;
    address public immutable owner;
    address public payout;

    mapping(address => Mandate) public mandates;
    /// @notice Per-holder reinvest price limit: kUSD base units per 1e18 display share (0 = no limit). The reinvest
    ///         leg demands at least amount x 1e18 / limit shares, so it never buys above the limit; if the pool
    ///         cannot fill at that price the leg falls back to the wallet.
    mapping(address => uint256) public reinvestMaxPrice;
    /// @notice Other income routed through mandates (e.g. KarryrRateSwap settlements), registered by the owner.
    mapping(address => bool) public incomeSource;

    event IncomeSourceSet(address indexed source, bool allowed);
    event MandateSet(address indexed holder, uint16 repayBps, uint16 reinvestBps, uint16 savingsBps, address savingsTo);
    event MandateCleared(address indexed holder);
    event MandateExecuted(
        uint256 indexed actionId,
        address indexed holder,
        uint256 amount,
        uint256 repaid,
        uint256 reinvested,
        uint256 saved,
        uint256 residual
    );
    event MandateRepayFailed(uint256 indexed actionId, address indexed holder, uint256 amount, bytes reason);
    event MandateReinvestFailed(uint256 indexed actionId, address indexed holder, uint256 amount, bytes reason);
    event Reinvested(uint256 indexed actionId, address indexed holder, uint256 cashIn, uint256 sharesOut);

    error BadSplit();
    error NoSavingsAddress();
    error NotPayout();
    error NotOwner();
    error AlreadySet();
    error OnlySelf();

    constructor(IERC20 kusd_, IERC20 usdc_, IAavePool pool_, KarryrUsdRouter router_, IReinvestPool reinvestPool_) {
        kusd = kusd_;
        usdc = usdc_;
        pool = pool_;
        router = router_;
        reinvestPool = reinvestPool_;
        owner = msg.sender;
    }

    function setPayout(address p) external {
        if (msg.sender != owner) revert NotOwner();
        if (payout != address(0)) revert AlreadySet();
        payout = p;
    }

    function setIncomeSource(address source, bool allowed) external {
        if (msg.sender != owner) revert NotOwner();
        incomeSource[source] = allowed;
        emit IncomeSourceSet(source, allowed);
    }

    function setMandate(uint16 repayBps, uint16 reinvestBps, uint16 savingsBps, address savingsTo) external {
        if (uint256(repayBps) + reinvestBps + savingsBps != BPS) revert BadSplit();
        if (savingsBps != 0 && savingsTo == address(0)) revert NoSavingsAddress();
        mandates[msg.sender] = Mandate(repayBps, reinvestBps, savingsBps, savingsTo, true);
        emit MandateSet(msg.sender, repayBps, reinvestBps, savingsBps, savingsTo);
    }

    function setReinvestMaxPrice(uint256 maxPrice) external {
        reinvestMaxPrice[msg.sender] = maxPrice;
    }

    function clearMandate() external {
        delete mandates[msg.sender];
        emit MandateCleared(msg.sender);
    }

    function isMandated(address holder) external view returns (bool) {
        return mandates[holder].on;
    }

    /// @notice Called by KarryrPayout (dividends) or a registered income source (other income) after it transferred
    ///         `amount` kUSD here. `actionId` is the dividend action, or the source's own reference for other income.
    function execute(uint256 actionId, address holder, uint256 amount) external {
        if (msg.sender != payout && !incomeSource[msg.sender]) revert NotPayout();
        Mandate memory m = mandates[holder];
        uint256 repayAmt = amount * m.repayBps / BPS;
        uint256 reinvestAmt = amount * m.reinvestBps / BPS;
        uint256 saveAmt = amount * m.savingsBps / BPS;
        uint256 residual = amount - repayAmt - reinvestAmt - saveAmt;
        uint256 toWallet = residual;
        uint256 repaid;

        if (repayAmt > 0) {
            try this.repayLeg(holder, repayAmt) returns (uint256 r) {
                repaid = r;
            } catch (bytes memory reason) {
                toWallet += repayAmt;
                emit MandateRepayFailed(actionId, holder, repayAmt, reason);
            }
        }
        uint256 reinvested;
        if (reinvestAmt > 0) {
            try this.reinvestLeg(holder, reinvestAmt) returns (uint256 sharesOut) {
                reinvested = reinvestAmt;
                emit Reinvested(actionId, holder, reinvestAmt, sharesOut);
            } catch (bytes memory reason) {
                toWallet += reinvestAmt;
                emit MandateReinvestFailed(actionId, holder, reinvestAmt, reason);
            }
        }
        if (saveAmt > 0) kusd.safeTransfer(m.savingsTo, saveAmt);
        if (toWallet > 0) kusd.safeTransfer(holder, toWallet);
        emit MandateExecuted(actionId, holder, amount, repaid, reinvested, saveAmt, residual);
    }

    /// @dev Buys kAAPL with `amt` kUSD from the demo pool and sends the shares to the holder. Self-call only.
    function reinvestLeg(address holder, uint256 amt) external returns (uint256 sharesOut) {
        if (msg.sender != address(this)) revert OnlySelf();
        kusd.forceApprove(address(reinvestPool), amt);
        uint256 limit = reinvestMaxPrice[holder];
        sharesOut = reinvestPool.swapCashForShares(amt, limit == 0 ? 0 : amt * 1e18 / limit);
        reinvestPool.stock().safeTransfer(holder, sharesOut);
    }

    /// @dev External so a failure rolls back the whole leg (try/catch in execute). Callable only by this contract.
    function repayLeg(address holder, uint256 amt) external returns (uint256 repaid) {
        if (msg.sender != address(this)) revert OnlySelf();
        kusd.forceApprove(address(router), amt);
        router.swap(amt);
        usdc.forceApprove(address(pool), amt);
        repaid = pool.repay(address(usdc), amt, VARIABLE, holder);
        if (repaid < amt) usdc.safeTransfer(holder, amt - repaid);
    }
}
