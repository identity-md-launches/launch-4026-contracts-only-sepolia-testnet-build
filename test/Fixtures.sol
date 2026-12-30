// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IEinPaperProofNFT} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinPaperProofNFT} from "../src/EinPaperProofNFT.sol";
import {EinTileBaseV2} from "../src/EinTileBaseV2.sol";

abstract contract Fixtures is Test {
    address internal constant SAFE = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;
    uint256 internal constant PRICE = 0.005 ether;
    uint64 internal constant CAP = 732_433_546_689_075;
    bytes32 internal constant ROOT = 0x95c14c29f6497714372e28ad8b472e677919e0fb32d3257cd278a3be4c938c4e;
    string internal constant PACK = "ipfs://bafybeibjwqntehohgcngtvda5savmsi3pws5bjpdifdeq6k2zocnjvyr3e";
    address internal alice = makeAddr("Alice");
    address internal bob = makeAddr("Bob");
    EinPaperProofNFT internal paper;
    EinTileBaseV2 internal tiles;

    function setUp() public virtual {
        vm.chainId(11155111);
        paper = new EinPaperProofNFT(SAFE, PRICE);
        tiles = new EinTileBaseV2(SAFE, PRICE);
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
        vm.deal(address(this), 100 ether);
    }

    function _proof() internal pure returns (IEinPaperProofNFT.Proof memory) {
        return IEinPaperProofNFT.Proof(ROOT, keccak256("test lean"), keccak256("test audit tx"), 10, 0);
    }

    function _id(bytes32 root) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(root)));
    }

    /// @dev The House records the one record a root may be minted with.
    function _verify(address to, IEinPaperProofNFT.Proof memory p, string memory pack, string memory corrections)
        internal
    {
        bytes32 commitment = paper.paperCommitment(to, p, pack, corrections);
        vm.prank(paper.owner());
        paper.verifyPaper(p.merkle, commitment);
    }

    function _paper() internal returns (uint256 id) {
        id = _id(ROOT);
        _verify(alice, _proof(), PACK, "");
        paper.mint{value: PRICE}(alice, id, _proof(), PACK, "");
    }

    function _root(uint64 id) internal returns (uint256) {
        tiles.mint{value: PRICE}(alice, id, 0, 1);
        return uint256(id) + 1;
    }

    // Synthetic adjacency for tests. The numbers encode no geographic ordering.
    function _row() internal pure returns (uint64[] memory ids) {
        ids = new uint64[](6);
        ids[0] = 184;
        ids[1] = 92;
        ids[2] = 0;
        ids[3] = 616;
        ids[4] = CAP - 1;
        ids[5] = 25;
    }

    function _configure(uint64 id) internal {
        vm.prank(SAFE);
        tiles.setNeighbours(id, 63, _row());
    }

    function _assertTile(uint64 id, uint256 parent, uint8 mask, address holder) internal view {
        uint256 tokenId = uint256(id) + 1;
        (uint64 stored, uint256 actualParent, uint8 actualMask) = tiles.tile(tokenId);
        assertTrue(tiles.occupied(id));
        assertEq(stored, id);
        assertEq(actualParent, parent);
        assertEq(actualMask, mask);
        assertEq(tiles.ownerOf(tokenId), holder);
    }
}
