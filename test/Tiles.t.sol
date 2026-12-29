// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC4906} from "@openzeppelin/contracts/interfaces/IERC4906.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IEinTileBaseV2} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinCollection} from "../src/EinCollection.sol";
import {EinTileBaseV2} from "../src/EinTileBaseV2.sol";
import {Fixtures} from "./Fixtures.sol";

contract TilesTest is Fixtures {
    uint64 internal constant BASE = 41;
    uint256 internal constant TOKEN = 42;

    function test_CapIsExclusiveAndZeroIsARealTile() public {
        assertEq(tiles.MAX_TILES(), CAP);
        IEinTileBaseV2(address(tiles)).mint{value: PRICE}(alice, 0, 0, 1);
        _root(CAP - 1);
        _assertTile(0, 0, 1, alice);
        _assertTile(CAP - 1, 0, 1, alice);
        vm.expectRevert(EinTileBaseV2.TileOutOfRange.selector);
        tiles.mint{value: PRICE}(bob, CAP, 0, 1);
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.TileOutOfRange.selector);
        tiles.expand{value: PRICE}(1, 2, CAP);
        assertEq(tiles.totalSupply(), 2);
    }

    function test_CannotPreloadSlotsOrInventParents() public {
        _root(BASE);
        vm.expectRevert(EinTileBaseV2.InvalidRoot.selector);
        tiles.mint{value: PRICE}(alice, 23, TOKEN, 1);
        vm.expectRevert(EinTileBaseV2.InvalidRoot.selector);
        tiles.mint{value: PRICE}(bob, 23, 0, 0);
        vm.expectRevert(EinTileBaseV2.InvalidRoot.selector);
        tiles.mint{value: PRICE}(alice, 23, 0, 63);
        assertFalse(tiles.occupied(23));
        _assertTile(BASE, 0, 1, alice);
    }

    function test_NonexistentTokenCannotAliasATileByTruncation() public {
        _root(BASE);
        uint256 aliasId = (uint256(1) << 192) | TOKEN;
        bytes memory missing = abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, aliasId);
        vm.expectRevert(missing);
        tiles.tile(aliasId);
        vm.prank(alice);
        vm.expectRevert(missing);
        tiles.expand{value: PRICE}(aliasId, 1, 92);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 0));
        tiles.tile(0);
    }

    function test_FiveChildrenAndNoSixthExpansion() public {
        _configure(BASE);
        _root(BASE);
        uint64[] memory row = _row();
        uint8 expectedMask = 1;
        for (uint8 slot = 1; slot <= 5; slot++) {
            vm.expectEmit(true, true, true, true, address(tiles));
            emit EinTileBaseV2.Expanded(TOKEN, slot, row[slot]);
            vm.expectEmit(false, false, false, true, address(tiles));
            emit IERC4906.MetadataUpdate(TOKEN);
            vm.prank(alice);
            tiles.expand{value: PRICE}(TOKEN, slot, row[slot]);
            expectedMask |= uint8(1) << slot;
            _assertTile(BASE, 0, expectedMask, alice);
            _assertTile(row[slot], TOKEN, 1, alice);
            assertEq(SAFE.balance, (uint256(slot) + 1) * PRICE);
            assertEq(address(tiles).balance, 0);
            vm.prank(alice);
            vm.expectRevert(EinTileBaseV2.SlotTaken.selector);
            tiles.expand{value: PRICE}(TOKEN, slot, 77);
        }
        for (uint8 slot = 1; slot <= 5; slot++) {
            vm.prank(alice);
            vm.expectRevert(EinTileBaseV2.SlotTaken.selector);
            tiles.expand{value: PRICE}(TOKEN, slot, row[slot]);
        }
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.InvalidSlot.selector);
        tiles.expand{value: PRICE}(TOKEN, 0, row[0]);
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.InvalidSlot.selector);
        tiles.expand{value: PRICE}(TOKEN, 6, 79);
        _assertTile(BASE, 0, 63, alice);
        assertEq(tiles.totalSupply(), 6);
        assertFalse(tiles.occupied(row[0]));
        assertEq(SAFE.balance, 6 * PRICE);
    }

    function test_ChildCanExpandAfterIndependentTransfer() public {
        _root(BASE);
        _configure(BASE);
        vm.prank(alice);
        tiles.expand{value: PRICE}(TOKEN, 1, 92);
        vm.prank(alice);
        tiles.safeTransferFrom(alice, bob, 93);
        uint64[] memory next = _row();
        next[0] = BASE;
        next[1] = 818;
        vm.prank(SAFE);
        tiles.setNeighbours(92, 63, next);
        vm.prank(bob);
        tiles.expand{value: PRICE}(93, 1, 818);
        _assertTile(BASE, 0, 3, alice);
        _assertTile(92, TOKEN, 3, bob);
        _assertTile(818, 93, 1, bob);
        assertEq(tiles.totalSupply(), 3);
    }

    function test_OperatorAndFormerHolderCannotExpand() public {
        _root(BASE);
        _configure(BASE);
        vm.prank(alice);
        tiles.setApprovalForAll(bob, true);
        vm.prank(bob);
        vm.expectRevert(EinCollection.NotHolder.selector);
        tiles.expand{value: PRICE}(TOKEN, 1, 92);
        vm.prank(bob);
        tiles.transferFrom(alice, bob, TOKEN);
        vm.prank(alice);
        vm.expectRevert(EinCollection.NotHolder.selector);
        tiles.expand{value: PRICE}(TOKEN, 1, 92);
        vm.prank(bob);
        tiles.expand{value: PRICE}(TOKEN, 1, 92);
        _assertTile(92, TOKEN, 1, bob);
        _assertTile(BASE, 0, 3, bob);
    }

    function test_OccupiedChildNeverConsumesASecondParentsBit() public {
        _root(BASE);
        _root(62);
        _configure(BASE);
        _configure(62);
        vm.prank(alice);
        tiles.expand{value: PRICE}(TOKEN, 5, 25);
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.TileOccupied.selector);
        tiles.expand{value: PRICE}(63, 5, 25);
        vm.expectRevert(EinTileBaseV2.TileOccupied.selector);
        tiles.mint{value: PRICE}(bob, 25, 0, 1);
        _root(92);
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.TileOccupied.selector);
        tiles.expand{value: PRICE}(63, 1, 92);
        _assertTile(62, 0, 1, alice);
        _assertTile(25, TOKEN, 1, alice);
        assertEq(SAFE.balance, 4 * PRICE);
    }

    function testFuzz_AllInvalidSlotsRevert(uint8 slot) public {
        vm.assume(slot == 0 || slot > 5);
        _root(BASE);
        _configure(BASE);
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.InvalidSlot.selector);
        tiles.expand{value: PRICE}(TOKEN, slot, 92);
        _assertTile(BASE, 0, 1, alice);
    }

    function testFuzz_RejectHighIdsForMintsAndChildren(uint64 raw) public {
        uint64 id = uint64(bound(raw, CAP, type(uint64).max));
        _root(BASE);
        _configure(BASE);
        vm.expectRevert(EinTileBaseV2.TileOutOfRange.selector);
        tiles.mint{value: PRICE}(alice, id, 0, 1);
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.TileOutOfRange.selector);
        tiles.expand{value: PRICE}(TOKEN, 3, id);
        assertFalse(tiles.occupied(id));
        _assertTile(BASE, 0, 1, alice);
    }

    function testFuzz_RootIsUniqueAfterTransferAndInvalidMasksRevert(uint64 raw, uint8 mask) public {
        uint64 id = raw % CAP;
        if (mask != 1) {
            vm.expectRevert(EinTileBaseV2.InvalidRoot.selector);
            tiles.mint{value: PRICE}(bob, id, 0, mask);
        }
        uint256 tokenId = _root(id);
        vm.prank(alice);
        tiles.transferFrom(alice, bob, tokenId);
        vm.expectRevert(EinTileBaseV2.TileOccupied.selector);
        tiles.mint{value: PRICE}(alice, id, 0, 1);
        _assertTile(id, 0, 1, bob);
        assertEq(SAFE.balance, PRICE);
        assertEq(tiles.totalSupply(), 1);
    }
}

contract NeighboursTest is Fixtures {
    function test_EveryPossibleBoundaryMaskDecodesInSlotOrder() public {
        // All 32 combinations of available slots while bit zero stays bundled.
        for (uint8 present = 1; present <= 63; present += 2) {
            uint64 source = 1000 + uint64(present);
            uint256 length = 0;
            for (uint8 s; s < 6; ++s) {
                if (present & (uint8(1) << s) != 0) ++length;
            }
            uint64[] memory row = new uint64[](length);
            for (uint64 i; i < length; ++i) {
                row[i] = CAP - 1 - i;
            }
            vm.prank(SAFE);
            tiles.setNeighbours(source, present, row);
            (uint8 stored, uint64[6] memory slots) = tiles.neighbourhood(source);
            assertEq(stored, present);
            uint256 index = 0;
            for (uint8 s; s < 6; ++s) {
                if (stored & (uint8(1) << s) != 0) assertEq(slots[s], row[index++]);
            }
            assertEq(index, length);
        }
    }

    function test_LargestParentAndZeroChildPreserveBothIds() public {
        uint256 id = _root(CAP - 1);
        uint64[] memory row = _row();
        row[4] = CAP - 2;
        vm.prank(SAFE);
        tiles.setNeighbours(CAP - 1, 63, row);
        vm.prank(alice);
        tiles.expand{value: PRICE}(id, 2, 0);
        _assertTile(CAP - 1, 0, 5, alice);
        _assertTile(0, CAP, 1, alice);
    }

    function test_WriteOnceOnlyOwnerAndNoExpansionWithoutRow() public {
        uint256 id = _root(14);
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.NeighboursNotConfigured.selector);
        tiles.expand{value: PRICE}(id, 1, 92);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        tiles.setNeighbours(14, 63, _row());
        vm.expectEmit(true, false, false, true, address(tiles));
        emit EinTileBaseV2.NeighboursSet(14, 63, _row());
        _configure(14);
        vm.prank(SAFE);
        vm.expectRevert(EinTileBaseV2.NeighboursAlreadySet.selector);
        tiles.setNeighbours(14, 63, _row());
        _assertTile(14, 0, 1, alice);
    }

    function test_SparseBoundaryHasMissingSlotsAndARealZeroNeighbour() public {
        uint256 id = _root(14);
        uint64[] memory edges = new uint64[](3);
        edges[0] = 11;
        edges[1] = 0;
        edges[2] = 789;
        vm.prank(SAFE);
        tiles.setNeighbours(14, 37, edges); // slots 0, 2, 5
        (uint8 present, uint64[6] memory slots) = tiles.neighbourhood(14);
        assertEq(present, 37);
        assertEq(slots[0], 11);
        assertEq(slots[2], 0);
        assertEq(slots[5], 789);
        vm.startPrank(alice);
        vm.expectRevert(EinTileBaseV2.NotNeighbour.selector);
        tiles.expand{value: PRICE}(id, 1, 0);
        vm.expectRevert(EinTileBaseV2.NotNeighbour.selector);
        tiles.expand{value: PRICE}(id, 2, 11);
        vm.expectRevert(EinTileBaseV2.NotNeighbour.selector);
        tiles.expand{value: PRICE}(id, 2, 789);
        tiles.expand{value: PRICE}(id, 2, 0);
        tiles.expand{value: PRICE}(id, 5, 789);
        vm.stopPrank();
        _assertTile(14, 0, 37, alice);
        _assertTile(0, id, 1, alice);
    }

    function test_RejectMalformedRowsAndAllowRetry() public {
        uint64[] memory ids = _row();
        vm.startPrank(SAFE);
        vm.expectRevert(EinTileBaseV2.TileOutOfRange.selector);
        tiles.setNeighbours(CAP, 63, ids);
        vm.expectRevert(EinTileBaseV2.InvalidNeighbours.selector);
        tiles.setNeighbours(14, 64 | 63, ids);
        vm.expectRevert(EinTileBaseV2.InvalidNeighbours.selector);
        tiles.setNeighbours(14, 62, ids);
        vm.expectRevert(EinTileBaseV2.InvalidNeighbours.selector);
        tiles.setNeighbours(14, 7, ids);
        vm.expectRevert(EinTileBaseV2.InvalidNeighbours.selector);
        tiles.setNeighbours(14, 3, new uint64[](1));
        ids[5] = CAP;
        vm.expectRevert(EinTileBaseV2.InvalidNeighbours.selector);
        tiles.setNeighbours(14, 63, ids);
        ids[5] = 14;
        vm.expectRevert(EinTileBaseV2.InvalidNeighbours.selector);
        tiles.setNeighbours(14, 63, ids);
        ids[5] = ids[0];
        vm.expectRevert(EinTileBaseV2.InvalidNeighbours.selector);
        tiles.setNeighbours(14, 63, ids);
        tiles.setNeighbours(14, 63, _row());
        vm.stopPrank();
    }

    function testFuzz_RejectUnrelatedChildEvenWhenFree(uint8 slot, uint64 child) public {
        slot = 1 + slot % 5;
        child %= CAP;
        vm.assume(child != 14 && child != _row()[slot]);
        uint256 id = _root(14);
        _configure(14);
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.NotNeighbour.selector);
        tiles.expand{value: PRICE}(id, slot, child);
        _assertTile(14, 0, 1, alice);
        assertFalse(tiles.occupied(child));
        assertEq(SAFE.balance, PRICE);
    }
}
