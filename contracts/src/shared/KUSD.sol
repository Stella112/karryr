// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title kUSD — demo dividend cash (6 decimals, like USDC). Owner-mintable; testnet only.
contract KUSD is ERC20 {
    address public immutable owner;

    error NotOwner();

    constructor() ERC20("KARRYR Demo USD", "kUSD") {
        owner = msg.sender;
    }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        if (msg.sender != owner) revert NotOwner();
        _mint(to, amount);
    }
}
