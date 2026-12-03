// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {KarryrStock} from "../shared/KarryrStock.sol";
import {CustodyLedger} from "./CustodyLedger.sol";

/// @title KarryrVault — KARRYR Rights adapter: a portfolio vault (ERC-4626-style, single asset kAAPL).
/// @notice Vault shares are minted 1:1 against raw kAAPL deposited, so each shareholder owns exactly their shares'
///         worth of the vault's kAAPL. Every share movement (deposit, withdraw, transfer) re-attributes custody, so
///         the dividend goes pro-rata to whoever holds vault shares at the record time. kAAPL sent to the vault
///         directly is not backed by shares: it is unattributed and its dividend is withheld.
contract KarryrVault is ERC20, CustodyLedger {
    KarryrStock public immutable stock;

    event VaultDeposit(address indexed user, uint256 amountRaw);
    event VaultWithdraw(address indexed user, uint256 amountRaw);

    constructor(KarryrStock stock_) ERC20("KARRYR kAAPL Vault Share", "vkAAPL") {
        stock = stock_;
    }

    function totalAssetsRaw() external view returns (uint256) {
        return totalSupply();
    }

    function deposit(uint256 amountRaw) external {
        stock.transferRawFrom(msg.sender, address(this), amountRaw);
        _mint(msg.sender, amountRaw);
        emit VaultDeposit(msg.sender, amountRaw);
    }

    function withdraw(uint256 shares) external {
        _burn(msg.sender, shares);
        stock.transferRaw(msg.sender, shares);
        emit VaultWithdraw(msg.sender, shares);
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (from != address(0)) _setHeld(from, balanceOf(from), KIND_VAULT);
        if (to != address(0) && to != from) _setHeld(to, balanceOf(to), KIND_VAULT);
    }
}
