// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice A contract that holds kAAPL on behalf of beneficiaries (lending collateral, vesting, claim links, vaults).
///         KarryrPayout calls this to re-verify the Register's custody attribution at a record time.
interface ICustody {
    /// @return Raw kAAPL held for `beneficiary` at the end of timestamp `t`.
    function custodyRawAt(address beneficiary, uint256 t) external view returns (uint256);
}
