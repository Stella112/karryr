// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ICustody} from "../interfaces/ICustody.sol";

/// @title CustodyLedger — shared attribution ledger for KARRYR Rights adapters.
/// @notice An adapter holds kAAPL for someone else. For every beneficiary it records the raw amount held for them,
///         with timestamped checkpoints (re-verified by KarryrPayout through custodyRawAt), and emits
///         Custody(beneficiary, amountRaw, kind, time) with the ABSOLUTE new amount so KarryrRegister can attribute
///         the dividend to the beneficiary instead of the adapter.
abstract contract CustodyLedger is ICustody {
    uint8 public constant KIND_VESTING = 1;
    uint8 public constant KIND_CLAIM_LINK = 2;
    uint8 public constant KIND_VAULT = 3;
    uint8 public constant KIND_ESCROW = 4;

    struct Ckpt {
        uint64 time;
        uint192 raw;
    }

    mapping(address => Ckpt[]) internal _ck;
    mapping(address => uint256) public heldRaw;

    event Custody(address indexed beneficiary, uint256 amountRaw, uint8 kind, uint256 time);

    function custodyRawAt(address beneficiary, uint256 t) external view returns (uint256) {
        Ckpt[] storage ck = _ck[beneficiary];
        uint256 lo;
        uint256 hi = ck.length;
        while (lo < hi) {
            uint256 mid = (lo + hi) / 2;
            if (ck[mid].time <= t) lo = mid + 1;
            else hi = mid;
        }
        return lo == 0 ? 0 : ck[lo - 1].raw;
    }

    function _setHeld(address beneficiary, uint256 v, uint8 kind) internal {
        heldRaw[beneficiary] = v;
        Ckpt[] storage ck = _ck[beneficiary];
        uint256 n = ck.length;
        if (n > 0 && ck[n - 1].time == block.timestamp) ck[n - 1].raw = uint192(v);
        else ck.push(Ckpt(uint64(block.timestamp), uint192(v)));
        emit Custody(beneficiary, v, kind, block.timestamp);
    }
}
