// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {EinCollection} from "../src/EinCollection.sol";
import {EinPaperProofNFT} from "../src/EinPaperProofNFT.sol";
import {EinTileBaseV2} from "../src/EinTileBaseV2.sol";
import {Fixtures} from "./Fixtures.sol";

contract CollectionsTest is Fixtures {
    function test_InitialConditionsAndInterfaces() public view {
        assertEq(paper.name(), "EIN Paper Proof");
        assertEq(paper.symbol(), "EINP");
        assertEq(tiles.name(), "EIN Tile Base v2");
        assertEq(tiles.symbol(), "EINTB");
        assertEq(paper.treasury(), SAFE);
        assertEq(tiles.treasury(), SAFE);
        assertEq(paper.mintPrice(), PRICE);
        assertEq(tiles.mintPrice(), PRICE);
        string memory expected = "CC BY-NC 4.0; commercial licensing on application";
        assertEq(paper.licence(), expected);
        assertEq(tiles.licence(), expected);
        _checkCollection(paper);
        _checkCollection(tiles);
    }

    function _checkCollection(EinCollection nft) private view {
        assertEq(nft.totalSupply(), 0);
        assertEq(address(nft).balance, 0);
        assertEq(nft.owner(), SAFE);
        assertEq(nft.pendingOwner(), address(0));
        assertTrue(nft.supportsInterface(0x01ffc9a7)); // ERC-165
        assertTrue(nft.supportsInterface(0x80ac58cd)); // ERC-721
        assertTrue(nft.supportsInterface(0x5b5e139f)); // ERC-721 metadata
        assertTrue(nft.supportsInterface(0x49064906)); // ERC-4906
        assertTrue(nft.supportsInterface(0x2a55205a)); // ERC-2981
        assertFalse(nft.supportsInterface(0xffffffff));
    }

    function test_ConstructorRejectsMissingHouse() public {
        bytes memory invalid = abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0));
        vm.expectRevert(invalid);
        new EinPaperProofNFT(address(0), PRICE);
        vm.expectRevert(invalid);
        new EinTileBaseV2(address(0), PRICE);
    }

    function test_ExplicitPricesAreIndependent() public {
        paper = new EinPaperProofNFT(SAFE, 7);
        tiles = new EinTileBaseV2(SAFE, 13);
        assertEq(paper.mintPrice(), 7);
        assertEq(tiles.mintPrice(), 13);
        _verify(alice, _proof(), PACK, "");
        paper.mint{value: 7}(alice, _id(ROOT), _proof(), PACK, "");
        tiles.mint{value: 13}(alice, 12, 0, 1);
        _configure(12);
        vm.prank(alice);
        tiles.expand{value: 13}(13, 1, 92);
        assertEq(SAFE.balance, 33);
    }

    function _handOver(EinCollection nft) private {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        nft.transferOwnership(alice);
        vm.prank(SAFE);
        nft.transferOwnership(alice);
        assertEq(nft.pendingOwner(), alice);
        assertEq(nft.owner(), SAFE);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        nft.acceptOwnership();
        vm.prank(alice);
        nft.acceptOwnership();
        assertEq(nft.owner(), alice);
        assertEq(nft.pendingOwner(), address(0));
    }

    function test_TwoStepTransferLeavesAllPaymentsAndRoyaltiesWithHouse() public {
        _handOver(tiles);
        _handOver(paper);
        assertEq(tiles.treasury(), SAFE);
        assertEq(paper.treasury(), SAFE);
        uint256 id = _paper();
        _root(19);
        _checkRoyalties(id, type(uint256).max);
        assertEq(SAFE.balance, 2 * PRICE);
        assertEq(alice.balance, 100 ether);
    }

    function _checkRoyalties(uint256 id, uint256 sale) private view {
        // Compute in whole and fractional groups of 10,000 wei to avoid any overflow in the test oracle.
        uint256 expected = (sale / 10_000) * 200 + (sale % 10_000) * 200 / 10_000;
        (address receiver, uint256 amount) = paper.royaltyInfo(id, sale);
        assertEq(receiver, SAFE);
        assertEq(amount, expected);
        (receiver, amount) = tiles.royaltyInfo(id, sale);
        assertEq(receiver, SAFE);
        assertEq(amount, expected);
        assertLe(amount * 50, sale);
        assertLt(sale - amount * 50, 50);
    }

    function test_RoyaltyRoundingAndUint256Boundary() public view {
        _checkRoyalties(0, 0);
        _checkRoyalties(1, 49);
        _checkRoyalties(1, 50);
        _checkRoyalties(1, 51);
        _checkRoyalties(1, 10_000);
        _checkRoyalties(1, type(uint256).max / 200 + 1);
        _checkRoyalties(type(uint256).max, type(uint256).max);
    }

    function testFuzz_ExactRoyalty(uint256 id, uint256 salePrice) public view {
        _checkRoyalties(id, salePrice);
    }

    function test_FlagsDefaultOffOnlyHolderMayOptInAndTransfersResetBoth() public {
        _checkFlags(paper, _paper());
        _checkFlags(tiles, _root(7));
    }

    function _checkFlags(EinCollection nft, uint256 id) private {
        (bool consent, bool governance) = nft.flags(id);
        assertFalse(consent || governance);
        vm.prank(alice);
        nft.approve(bob, id);
        vm.prank(bob);
        vm.expectRevert(EinCollection.NotHolder.selector);
        nft.setFlags(id, true, true);
        vm.prank(alice);
        nft.setFlags(id, true, true);
        (consent, governance) = nft.flags(id);
        assertTrue(consent && governance);
        vm.prank(bob);
        nft.safeTransferFrom(alice, bob, id);
        (consent, governance) = nft.flags(id);
        assertFalse(consent || governance);
        assertEq(nft.getApproved(id), address(0));
        vm.startPrank(bob);
        nft.setFlags(id, true, false);
        nft.transferFrom(bob, bob, id);
        vm.stopPrank();
        (consent, governance) = nft.flags(id);
        assertFalse(consent || governance);
    }
}
