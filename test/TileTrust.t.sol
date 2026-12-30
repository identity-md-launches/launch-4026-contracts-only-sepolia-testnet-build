// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {EinTileBaseV2} from "../src/EinTileBaseV2.sol";
import {Fixtures} from "./Fixtures.sol";

/// @dev Holds tiles and pays for expansions, but cannot take delivery of a safely minted child.
contract PlainHolder {
    function expand(EinTileBaseV2 tiles, uint256 tokenId, uint8 slot, uint64 child) external payable {
        tiles.expand{value: msg.value}(tokenId, slot, child);
    }
}

/// @dev Documented consequences of open root issuance and of the owner-published neighbour table.
contract TileTrustTest is Fixtures {
    address internal mallory = makeAddr("Mallory");

    function _ring() private pure returns (uint64[] memory ids) {
        ids = new uint64[](6);
        for (uint64 s; s < 6; ++s) {
            ids[s] = 11 + s;
        }
    }

    function test_AnyoneMayRootMintAPublishedNeighbourWhichClosesThatSlotAtNoCostToTheHolder() public {
        vm.prank(SAFE);
        tiles.setNeighbours(10, 63, _ring());
        uint256 token = _root(10);
        vm.deal(mallory, 6 * PRICE);
        vm.startPrank(mallory);
        for (uint64 t = 11; t <= 16; ++t) {
            tiles.mint{value: PRICE}(mallory, t, 0, 1);
        }
        vm.stopPrank();
        assertEq(tiles.ownerOf(12), mallory);

        uint256 before = alice.balance;
        vm.startPrank(alice);
        for (uint8 slot = 1; slot <= 5; ++slot) {
            vm.expectRevert(EinTileBaseV2.TileOccupied.selector);
            tiles.expand{value: PRICE}(token, slot, 11 + slot);
        }
        vm.stopPrank();
        assertEq(alice.balance, before);
        _assertTile(10, 0, 1, alice);
        assertEq(tiles.totalSupply(), 7);
        assertEq(SAFE.balance, 7 * PRICE);
        assertEq(address(tiles).balance, 0);
    }

    function test_HolderThatCannotReceiveERC721CannotExpandAndKeepsItsPayment() public {
        vm.prank(SAFE);
        tiles.setNeighbours(10, 63, _ring());
        uint256 token = _root(10);
        PlainHolder holder = new PlainHolder();
        vm.prank(alice);
        tiles.transferFrom(alice, address(holder), token);

        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(holder)));
        holder.expand{value: PRICE}(tiles, token, 1, 12);
        _assertTile(10, 0, 1, address(holder));
        assertFalse(tiles.occupied(12));
        assertEq(address(holder).balance, 0);
        assertEq(SAFE.balance, PRICE);
        assertEq(address(tiles).balance, 0);
    }

    function test_RenouncedOwnerFreezesUnpublishedRowsButNotRootIssuance() public {
        vm.prank(SAFE);
        tiles.setNeighbours(10, 63, _ring());
        uint256 published = _root(10);
        uint256 unpublished = _root(41);
        vm.prank(SAFE);
        tiles.renounceOwnership();

        vm.prank(SAFE);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, SAFE));
        tiles.setNeighbours(41, 63, _ring());
        vm.startPrank(alice);
        vm.expectRevert(EinTileBaseV2.NeighboursNotConfigured.selector);
        tiles.expand{value: PRICE}(unpublished, 1, 92);
        tiles.expand{value: PRICE}(published, 1, 12);
        tiles.mint{value: PRICE}(alice, 123_456_789, 0, 1);
        vm.stopPrank();
        _assertTile(10, 0, 3, alice);
        _assertTile(12, published, 1, alice);
        assertEq(tiles.totalSupply(), 4);
        assertEq(SAFE.balance, 4 * PRICE);
    }
}
