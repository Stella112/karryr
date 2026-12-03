// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// Split hooks driven by KarryrControl (KARRYR Sync). `num / den` is the multiplier change (10-for-1: 10 / 1).
interface ISplitTarget {
    function setSplitPaused(uint64 epoch, bool paused) external;
    function applySplit(uint64 epoch, uint256 num, uint256 den) external;
}
