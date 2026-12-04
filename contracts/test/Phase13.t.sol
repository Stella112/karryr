// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {KarryrAssetRegistry} from "../src/base/KarryrAssetRegistry.sol";

/// Multiple assets: one Register per asset, indexed on-chain by KarryrAssetRegistry.
contract Phase13Test is Test {
    KarryrAssetRegistry reg;

    function setUp() public {
        reg = new KarryrAssetRegistry(84532, 1301);
    }

    function _a(string memory sym, uint160 base) internal pure returns (KarryrAssetRegistry.Asset memory a) {
        a = KarryrAssetRegistry.Asset(sym, address(base + 1), address(base + 2), address(base + 3), address(base + 4), address(base + 5), address(base + 6), 0, false);
    }

    function test_registerTwoAssets_listAndLookup() public {
        uint256 a = reg.register(_a("kAAPL", 0x100));
        uint256 m = reg.register(_a("kMSFT", 0x200));
        assertEq(reg.assetCount(), 2);
        assertEq(reg.idOfSymbol(keccak256("kMSFT")), m + 1);
        KarryrAssetRegistry.Asset memory x = reg.asset(a);
        assertEq(x.symbol, "kAAPL");
        assertEq(x.register, address(0x102));
        assertTrue(x.active);
        assertGt(x.registeredAt, 0);
        assertEq(reg.assets().length, 2);
    }

    function test_duplicateSymbolRejected_retireKeepsRecord() public {
        reg.register(_a("kAAPL", 0x100));
        vm.expectRevert(abi.encodeWithSelector(KarryrAssetRegistry.DuplicateSymbol.selector, "kAAPL"));
        reg.register(_a("kAAPL", 0x300));
        reg.retire(0);
        assertFalse(reg.asset(0).active);
        assertEq(reg.asset(0).symbol, "kAAPL");
    }

    function test_ownerOnly_andValidation() public {
        vm.prank(address(0xBAD));
        vm.expectRevert(KarryrAssetRegistry.NotOwner.selector);
        reg.register(_a("kX", 0x100));
        KarryrAssetRegistry.Asset memory bad = _a("", 0x100);
        vm.expectRevert(KarryrAssetRegistry.BadAsset.selector);
        reg.register(bad);
        vm.expectRevert(abi.encodeWithSelector(KarryrAssetRegistry.UnknownAsset.selector, 5));
        reg.asset(5);
    }
}
