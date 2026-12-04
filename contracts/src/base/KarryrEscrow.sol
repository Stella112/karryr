// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {KarryrStock} from "../shared/KarryrStock.sol";
import {CustodyLedger} from "./CustodyLedger.sol";

/// @title KarryrEscrow — KARRYR Rights adapter: shares held in escrow under an agreement.
/// @notice A depositor escrows shares for a beneficiary. The agreement names who receives the income while the
///         shares are escrowed (`incomeTo`: depositor or beneficiary) — that party is attributed the custody, so the
///         dividend follows the agreement and the escrow contract itself is never paid. The arbiter (or anyone after
///         releaseTime) releases the shares to the beneficiary; the arbiter may instead refund the depositor.
contract KarryrEscrow is CustodyLedger {
    struct Deal {
        address depositor;
        address beneficiary;
        address arbiter;
        address incomeTo;
        uint128 amountRaw;
        uint64 releaseTime;
        bool open;
    }

    KarryrStock public immutable stock;
    Deal[] public deals;

    event Escrowed(uint256 indexed id, address indexed depositor, address indexed beneficiary, uint256 amountRaw, address incomeTo, uint64 releaseTime);
    event Released(uint256 indexed id, address indexed to, uint256 amountRaw);

    error BadTerms();
    error NotOpen();
    error NotAllowed();

    constructor(KarryrStock stock_) {
        stock = stock_;
    }

    function dealCount() external view returns (uint256) {
        return deals.length;
    }

    function create(address beneficiary, uint256 amountRaw, address arbiter, bool incomeToBeneficiary, uint64 releaseTime)
        external
        returns (uint256 id)
    {
        if (beneficiary == address(0) || arbiter == address(0) || amountRaw == 0) revert BadTerms();
        stock.transferRawFrom(msg.sender, address(this), amountRaw);
        address incomeTo = incomeToBeneficiary ? beneficiary : msg.sender;
        id = deals.length;
        deals.push(Deal(msg.sender, beneficiary, arbiter, incomeTo, uint128(amountRaw), releaseTime, true));
        _setHeld(incomeTo, heldRaw[incomeTo] + amountRaw, KIND_ESCROW);
        emit Escrowed(id, msg.sender, beneficiary, amountRaw, incomeTo, releaseTime);
    }

    /// @notice To the beneficiary: by the arbiter at any time, or by anyone after the release time.
    function release(uint256 id) external {
        Deal storage d = deals[id];
        if (msg.sender != d.arbiter && block.timestamp < d.releaseTime) revert NotAllowed();
        _close(id, d.beneficiary);
    }

    /// @notice Back to the depositor: arbiter only.
    function refund(uint256 id) external {
        if (msg.sender != deals[id].arbiter) revert NotAllowed();
        _close(id, deals[id].depositor);
    }

    function _close(uint256 id, address to) internal {
        Deal storage d = deals[id];
        if (!d.open) revert NotOpen();
        d.open = false;
        _setHeld(d.incomeTo, heldRaw[d.incomeTo] - d.amountRaw, KIND_ESCROW);
        stock.transferRaw(to, d.amountRaw);
        emit Released(id, to, d.amountRaw);
    }
}
