// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// Subset of Aave v3 IPool used by KARRYR (signatures from aave-v3-core IPool.sol).
interface IAavePool {
    /// @param interestRateMode 2 = variable
    /// @return the final amount repaid
    function repay(address asset, uint256 amount, uint256 interestRateMode, address onBehalfOf)
        external
        returns (uint256);

    function getUserAccountData(address user)
        external
        view
        returns (
            uint256 totalCollateralBase,
            uint256 totalDebtBase,
            uint256 availableBorrowsBase,
            uint256 currentLiquidationThreshold,
            uint256 ltv,
            uint256 healthFactor
        );
}
