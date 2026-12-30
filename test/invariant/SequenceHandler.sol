// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC4906} from "@openzeppelin/contracts/interfaces/IERC4906.sol";
import {IEinPaperProofNFT} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinCollection} from "../../src/EinCollection.sol";
import {EinPaperProofNFT} from "../../src/EinPaperProofNFT.sol";
import {EinTileBaseV2} from "../../src/EinTileBaseV2.sol";

/// @dev The model only changes on expected successes. Expected failures check the precise revert data.
/// The graph is synthetic, intentionally small enough for frequent cross-parent collisions.
contract SequenceHandler is Test {
    uint64 internal constant CAP = 732_433_546_689_075;
    uint64 internal constant N = 16;
    uint256 internal constant PRICE = 0.005 ether;

    EinPaperProofNFT private immutable paper;
    EinTileBaseV2 private immutable tiles;
    address private immutable house;
    address private immutable alice;
    address private immutable bob;

    struct Edition {
        address holder;
        bytes32 proofDigest;
        bytes32 packDigest;
        bytes32 correctionsDigest;
    }

    struct Place {
        address holder;
        uint256 parent;
        uint8 mask;
    }

    mapping(bytes32 root => Edition) private editions;
    mapping(bytes32 root => bytes32) private commitments;
    bytes32[] private roots;
    mapping(uint64 id => Place) private places;
    uint64[] private minted;
    uint256 private lastSale;

    constructor(EinPaperProofNFT paper_, EinTileBaseV2 tiles_, address safe_, address alice_, address bob_) {
        paper = paper_;
        tiles = tiles_;
        house = safe_;
        alice = alice_;
        bob = bob_;
        for (uint64 i; i < N; ++i) {
            uint64[] memory children = new uint64[](6);
            for (uint8 s; s < 6; ++s) {
                children[s] = _edge(_coord(i), s);
            }
            vm.prank(house);
            tiles.setNeighbours(_coord(i), 63, children);
        }
    }

    function _coord(uint64 i) private pure returns (uint64) {
        return i == N - 1 ? CAP - 1 : i;
    }

    function _edge(uint64 id, uint8 slot) private pure returns (uint64) {
        uint64 i = id == CAP - 1 ? N - 1 : id;
        return _coord((i + 1 + slot) % N);
    }

    function _id(bytes32 root) private pure returns (uint256) {
        return uint256(keccak256(abi.encode(root)));
    }

    function _other(address holder) private view returns (address) {
        return holder == alice ? bob : alice;
    }

    function publish(bytes32 root, bytes32 lean, uint32 count, uint8 axioms, bool chooseAlice) external {
        address recipient = chooseAlice ? alice : bob;
        IEinPaperProofNFT.Proof memory p =
            IEinPaperProofNFT.Proof(root, lean, keccak256(abi.encode(count)), count, axioms);
        string memory pack = string.concat("ein://", vm.toString(root));
        bool duplicate = editions[root].holder != address(0);
        if (!duplicate) _verifyAgainstForgeries(recipient, p, pack);
        if (duplicate) vm.expectRevert(EinPaperProofNFT.PaperAlreadyMinted.selector);
        vm.prank(_other(recipient));
        paper.mint{value: PRICE}(recipient, _id(root), p, pack, "");
        if (duplicate) return;
        editions[root] = Edition(recipient, keccak256(abi.encode(p)), keccak256(bytes(pack)), keccak256(""));
        roots.push(root);
    }

    /// @dev No payload reaches storage before the House commits to it, and only that payload afterwards.
    function _verifyAgainstForgeries(address recipient, IEinPaperProofNFT.Proof memory p, string memory pack) private {
        uint256 id = _id(p.merkle);
        bytes32 commitment = paper.paperCommitment(recipient, p, pack, "");
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, recipient));
        vm.prank(recipient);
        paper.verifyPaper(p.merkle, commitment);
        vm.expectRevert(EinPaperProofNFT.PaperNotVerified.selector);
        vm.prank(recipient);
        paper.mint{value: PRICE}(recipient, id, p, pack, "");

        vm.prank(house);
        paper.verifyPaper(p.merkle, commitment);
        commitments[p.merkle] = commitment;
        IEinPaperProofNFT.Proof memory forged =
            IEinPaperProofNFT.Proof(p.merkle, ~p.lean, p.imdTx, p.theorems, p.axiomClass);
        vm.startPrank(_other(recipient));
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(recipient, id, forged, pack, "");
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(_other(recipient), id, p, pack, "");
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(recipient, id, p, "ipfs://junk", "");
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(recipient, id, p, pack, "ipfs://fake-errata");
        vm.stopPrank();
    }

    function rejectPaper(uint256 seed, bool wrongId) external {
        bytes32 root = roots[seed % roots.length];
        IEinPaperProofNFT.Proof memory p = IEinPaperProofNFT.Proof(root, ~root, root, type(uint32).max, 255);
        uint256 id = _id(root);
        vm.expectRevert(wrongId ? EinPaperProofNFT.WrongTokenId.selector : EinPaperProofNFT.PaperAlreadyMinted.selector);
        vm.prank(bob);
        paper.mint{value: PRICE}(bob, wrongId ? id ^ 1 : id, p, "replacement", "edited");
    }

    function correct(uint256 seed, bytes32 revision, bool authorized) external {
        bytes32 root = roots[seed % roots.length];
        uint256 id = _id(root);
        string memory uri = string.concat("ipfs://", vm.toString(revision));
        address writer = authorized ? house : editions[root].holder;
        if (authorized) {
            vm.expectEmit(false, false, false, true, address(paper));
            emit IERC4906.MetadataUpdate(id);
        } else {
            vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, writer));
        }
        vm.prank(writer);
        paper.setCorrectionsURI(id, uri);
        if (authorized) editions[root].correctionsDigest = keccak256(bytes(uri));
    }

    function move(uint256 seed, bool isPaper) external {
        EinCollection collection;
        uint256 id;
        address from;
        if (isPaper) {
            bytes32 root = roots[seed % roots.length];
            id = _id(root);
            collection = paper;
            from = editions[root].holder;
            editions[root].holder = _other(from);
        } else {
            uint64 coord = minted[seed % minted.length];
            id = coord + 1;
            collection = tiles;
            from = places[coord].holder;
            places[coord].holder = _other(from);
        }
        vm.startPrank(from);
        collection.setFlags(id, true, true);
        collection.safeTransferFrom(from, _other(from), id);
        vm.stopPrank();
        (bool consent, bool governance) = collection.flags(id);
        assertFalse(consent || governance);
    }

    function mintTile(uint64 seed, bool chooseAlice) external {
        uint64 id = _coord(seed % N);
        address to = chooseAlice ? alice : bob;
        bool duplicate = places[id].holder != address(0);
        if (duplicate) vm.expectRevert(EinTileBaseV2.TileOccupied.selector);
        vm.prank(to);
        tiles.mint{value: PRICE}(to, id, 0, 1);
        if (duplicate) return;
        places[id] = Place(to, 0, 1);
        minted.push(id);
    }

    function expand(uint256 seed, uint8 rawSlot) external {
        uint64 id = minted[seed % minted.length];
        uint8 slot = 1 + rawSlot % 5;
        uint64 child = _edge(id, slot);
        Place storage parent = places[id];
        uint8 bit = uint8(1) << slot;
        bool taken = parent.mask & bit != 0;
        bool occupied = places[child].holder != address(0);
        if (taken) vm.expectRevert(EinTileBaseV2.SlotTaken.selector);
        else if (occupied) vm.expectRevert(EinTileBaseV2.TileOccupied.selector);

        vm.prank(parent.holder);
        tiles.expand{value: PRICE}(id + 1, slot, child);
        if (taken || occupied) return;
        parent.mask |= bit;
        places[child] = Place(parent.holder, id + 1, 1);
        minted.push(child);
    }

    function rejectExpansion(uint256 seed, uint8 kind, uint64 raw) external {
        uint64 id = minted[seed % minted.length];
        address caller = places[id].holder;
        uint8 slot = 1 + (kind / 5) % 5;
        uint64 child = _edge(id, slot);
        bytes4 reason;
        if (kind % 5 == 0) {
            caller = _other(caller);
            reason = EinCollection.NotHolder.selector;
        } else if (kind % 5 == 1) {
            slot = 0;
            reason = EinTileBaseV2.InvalidSlot.selector;
        } else if (kind % 5 == 2) {
            slot = uint8(6 + raw % 250);
            reason = EinTileBaseV2.InvalidSlot.selector;
        } else if (kind % 5 == 3) {
            child = CAP + raw % (type(uint64).max - CAP);
            reason = EinTileBaseV2.TileOutOfRange.selector;
        } else {
            child = _edge(id, 0);
            reason = places[id].mask & (uint8(1) << slot) != 0
                ? EinTileBaseV2.SlotTaken.selector
                : EinTileBaseV2.NotNeighbour.selector;
        }
        vm.expectRevert(reason);
        vm.prank(caller);
        tiles.expand{value: PRICE}(id + 1, slot, child);
    }

    function refusePayment(uint256 seed, bool isPaper, bool withData) external {
        bytes memory data = withData ? bytes(hex"ffffffff") : bytes("");
        address target = isPaper ? address(paper) : address(tiles);
        vm.prank(alice);
        (bool ok, bytes memory reason) = target.call{value: seed % (1 ether)}(data);
        assertFalse(ok);
        assertEq(reason, abi.encodeWithSelector(EinCollection.DirectPaymentRejected.selector));
        lastSale = seed;
    }

    function assertAccounting() external view {
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
        assertEq(house.balance, (roots.length + minted.length) * PRICE);
        _checkRoyalty(paper);
        _checkRoyalty(tiles);
    }

    function assertPapers() external view {
        assertEq(paper.totalSupply(), roots.length);
        for (uint256 i; i < roots.length; ++i) {
            bytes32 root = roots[i];
            uint256 id = _id(root);
            Edition storage model = editions[root];
            IEinPaperProofNFT.Proof memory actual = paper.proofOf(id);
            assertEq(actual.merkle, root);
            assertEq(keccak256(abi.encode(actual)), model.proofDigest);
            assertEq(keccak256(bytes(paper.packURI(id))), model.packDigest);
            assertEq(keccak256(bytes(paper.correctionsURI(id))), model.correctionsDigest);
            assertEq(paper.ownerOf(id), model.holder);
            assertEq(paper.verifiedCommitment(root), commitments[root]);
        }
    }

    function assertTiles() external view {
        assertEq(tiles.totalSupply(), minted.length);
        assertLe(minted.length, N);
        for (uint64 i; i < N; ++i) {
            uint64 id = _coord(i);
            Place storage model = places[id];
            assertEq(tiles.occupied(id), model.holder != address(0));
            if (model.holder == address(0)) continue;
            (uint64 actual, uint256 parent, uint8 mask) = tiles.tile(id + 1);
            assertEq(actual, id);
            assertLt(actual, CAP);
            assertEq(parent, model.parent);
            assertEq(tiles.ownerOf(id + 1), model.holder);
            assertEq(mask, model.mask);
            assertEq(mask & 1, 1);
            assertLe(mask, 63);
            uint8 bits = 0;
            for (uint8 s; s < 8; ++s) {
                if (mask & (uint8(1) << s) == 0) continue;
                ++bits;
                if (s > 0) assertEq(places[_edge(id, s)].parent, id + 1);
            }
            assertLe(bits, 6);
        }
    }

    function _checkRoyalty(EinCollection nft) private view {
        (address receiver, uint256 amount) = nft.royaltyInfo(1, lastSale);
        assertEq(receiver, house);
        assertEq(amount, lastSale / 50);
        (, amount) = nft.royaltyInfo(1, type(uint256).max);
        assertEq(amount, type(uint256).max / 50);
    }
}
