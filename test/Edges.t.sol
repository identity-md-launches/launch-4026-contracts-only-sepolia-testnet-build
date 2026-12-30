// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IEinPaperProofNFT, IEinTileBaseV2} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinCollection} from "../src/EinCollection.sol";
import {EinPaperProofNFT} from "../src/EinPaperProofNFT.sol";
import {EinTileBaseV2} from "../src/EinTileBaseV2.sol";
import {Fixtures} from "./Fixtures.sol";

/// @dev Runs one stored call from its token hook or on payment and keeps the result.
contract Actor is IERC721Receiver {
    address private target;
    uint256 private value;
    bytes private data;
    bool public ran;
    bool public ok;
    bytes public result;

    function plan(address target_, uint256 value_, bytes calldata data_) external {
        (target, value, data, ran, ok) = (target_, value_, data_, false, false);
    }

    function _run() private {
        if (target == address(0) || ran) return;
        ran = true;
        (ok, result) = target.call{value: value}(data);
    }

    receive() external payable {
        _run();
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        _run();
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract LoudReceiver is IERC721Receiver {
    error Declined(uint256 id);

    function onERC721Received(address, address, uint256 id, bytes calldata) external pure returns (bytes4) {
        revert Declined(id);
    }
}

/// @dev Four ways for an account implementation to fail its ERC-165 query.
contract BadAccount {
    uint8 private immutable kind;

    constructor(uint8 kind_) {
        kind = kind_;
    }

    function supportsInterface(bytes4 id) external view returns (bool) {
        if (kind == 0) return true; // also claims 0xffffffff
        if (kind == 1) return id == 0x01ffc9a7; // ERC-165 only
        if (kind == 2) revert();
        while (true) {} // spends whatever it is given
        return true;
    }
}

contract GoodAccount {
    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == 0x6faff5f1;
    }
}

contract EdgesTest is Fixtures {
    // `cast keccak` of ROOT: computed outside Solidity, over the raw 32 bytes.
    uint256 private constant KNOWN_ID = 0x2f91bcd11ea50c001e152350a5334df679ba68426e2ec61c2562a2f34f6ac510;

    function _unauthorized(address who) private pure returns (bytes memory) {
        return abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, who);
    }

    // ---- identity ----

    function test_TokenIdMatchesAnExternallyComputedVector() public {
        _verify(alice, _proof(), PACK, "");
        paper.mint{value: PRICE}(alice, KNOWN_ID, _proof(), PACK, "");
        assertEq(paper.ownerOf(KNOWN_ID), alice);
        assertEq(paper.proofOf(KNOWN_ID).merkle, ROOT);
    }

    function test_ZeroAndMaxRootsAreDistinctPapersAndRawRootIsNotAnId() public {
        IEinPaperProofNFT.Proof memory p = _proof();
        p.merkle = bytes32(0);
        vm.expectRevert(EinPaperProofNFT.WrongTokenId.selector);
        paper.mint{value: PRICE}(alice, 0, p, "", "");
        _verify(alice, p, "", "");
        paper.mint{value: PRICE}(alice, _id(p.merkle), p, "", "");
        p.merkle = bytes32(type(uint256).max);
        vm.expectRevert(EinPaperProofNFT.WrongTokenId.selector);
        paper.mint{value: PRICE}(alice, type(uint256).max, p, "", "");
        _verify(alice, p, "", "");
        paper.mint{value: PRICE}(alice, _id(p.merkle), p, "", "");
        assertEq(paper.totalSupply(), 2);
        assertEq(paper.balanceOf(alice), 2);
    }

    /// @dev Everything but the root may differ and the paper is still the same paper.
    function testFuzz_SameRootNeverMintsTwice(IEinPaperProofNFT.Proof memory p, IEinPaperProofNFT.Proof memory q)
        public
    {
        q.merkle = p.merkle;
        _verify(alice, p, PACK, "");
        paper.mint{value: PRICE}(alice, _id(p.merkle), p, PACK, "");
        vm.prank(bob);
        vm.expectRevert(EinPaperProofNFT.PaperAlreadyMinted.selector);
        paper.mint{value: PRICE}(bob, _id(p.merkle), q, "other", "other");
        // Nor can the House reopen the root for a second record once it is issued.
        bytes32 second = paper.paperCommitment(bob, q, "other", "other");
        vm.prank(SAFE);
        vm.expectRevert(EinPaperProofNFT.PaperAlreadyMinted.selector);
        paper.verifyPaper(p.merkle, second);
        vm.prank(bob);
        vm.expectRevert(EinPaperProofNFT.PaperAlreadyMinted.selector);
        paper.mint{value: PRICE}(bob, _id(p.merkle), q, "other", "other");
        assertEq(abi.encode(paper.proofOf(_id(p.merkle))), abi.encode(p));
    }

    function test_NoBurnSoNoRootOrTileCanBeIssuedAgain() public {
        uint256 id = _paper();
        _root(7);
        bytes memory reason = abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0));
        vm.startPrank(alice);
        vm.expectRevert(reason);
        paper.transferFrom(alice, address(0), id);
        vm.expectRevert(reason);
        tiles.transferFrom(alice, address(0), 8);
        vm.stopPrank();
        assertEq(paper.ownerOf(id), alice);
        assertEq(tiles.ownerOf(8), alice);
    }

    function test_StringsOfEveryStorageShapeAreReplacedWhole() public {
        uint256 id = _paper();
        uint256[6] memory lengths = [uint256(31), 5000, 32, 0, 33, 1];
        for (uint256 i; i < lengths.length; ++i) {
            bytes memory uri = new bytes(lengths[i]);
            for (uint256 j; j < uri.length; ++j) {
                uri[j] = bytes1(uint8(i + j));
            }
            vm.prank(SAFE);
            paper.setCorrectionsURI(id, string(uri));
            assertEq(bytes(paper.correctionsURI(id)), uri);
            assertEq(paper.packURI(id), PACK);
        }
    }

    // ---- calldata outside the declared types ----

    function test_OversizedWordsAreRejectedNotTruncated() public {
        _root(7);
        _configure(7);
        bytes4 mint = IEinTileBaseV2.mint.selector;
        bytes4 expand = IEinTileBaseV2.expand.selector;
        uint256 wide = 1 << 64;
        _mustFail(address(tiles), abi.encodeWithSelector(mint, alice, wide | 11, 0, 1));
        _mustFail(address(tiles), abi.encodeWithSelector(mint, alice, 11, 0, 257));
        _mustFail(address(tiles), abi.encodeWithSelector(expand, 8, 257, 92));
        _mustFail(address(tiles), abi.encodeWithSelector(expand, 8, 1, wide | 92));
        // The proof tuple's narrow fields follow the merkle, lean and transaction words.
        bytes memory data = abi.encodeCall(IEinPaperProofNFT.mint, (alice, _id(ROOT), _proof(), PACK, ""));
        IEinPaperProofNFT.Proof memory widest = _proof();
        widest.axiomClass = 255;
        _verify(alice, widest, PACK, "");
        _mustFail(address(paper), _setWord(data, 5, 1 << 32));
        _mustFail(address(paper), _setWord(data, 6, 1 << 8));
        assertEq(paper.totalSupply(), 0);
        assertEq(tiles.totalSupply(), 1);
        // The same bytes with a word that fits do mint, so the offsets above are the intended ones.
        vm.prank(alice);
        (bool ok,) = address(paper).call{value: PRICE}(_setWord(data, 6, 255));
        assertTrue(ok);
        assertEq(paper.proofOf(_id(ROOT)).axiomClass, 255);
    }

    function _mustFail(address target, bytes memory data) private {
        vm.prank(alice);
        (bool ok,) = target.call{value: PRICE}(data);
        assertFalse(ok);
    }

    function _setWord(bytes memory data, uint256 index, uint256 word) private pure returns (bytes memory copy) {
        copy = bytes.concat(data);
        assembly ("memory-safe") {
            mstore(add(add(copy, 36), mul(index, 32)), word)
        }
    }

    function test_ParentIdsThatTruncateToZeroAreStillInvalid() public {
        uint256[4] memory parents = [uint256(1), 1 << 64, 1 << 255, type(uint256).max];
        for (uint256 i; i < parents.length; ++i) {
            vm.expectRevert(EinTileBaseV2.InvalidRoot.selector);
            tiles.mint{value: PRICE}(alice, 11, parents[i], 1);
        }
        assertFalse(tiles.occupied(11));
    }

    function test_OnlyTheBundledMaskIsAcceptedOutOfAll256() public {
        for (uint256 mask; mask < 256; ++mask) {
            if (mask == 1) continue;
            vm.expectRevert(EinTileBaseV2.InvalidRoot.selector);
            tiles.mint{value: PRICE}(alice, 11, 0, uint8(mask));
        }
        assertEq(tiles.totalSupply(), 0);
    }

    // ---- value ----

    function testFuzz_NoCalldataFromTheOwnerMakesEitherCollectionKeepOrPayEth(
        bytes4 selector,
        bytes calldata body,
        uint256 value,
        uint256 held
    ) public {
        value = bound(value, 1, 10 ether);
        if (value == PRICE) ++value;
        held = bound(held, 0, 10 ether);
        _noEffect(address(paper), bytes.concat(selector, body), value, held);
        _noEffect(address(tiles), bytes.concat(selector, body), value, held);
        _noEffect(address(paper), body, value, held);
        _noEffect(address(tiles), body, value, held);
    }

    function _noEffect(address target, bytes memory data, uint256 value, uint256 held) private {
        vm.deal(target, held);
        vm.deal(SAFE, value);
        vm.prank(SAFE);
        (bool ok,) = target.call{value: value}(data);
        assertFalse(ok);
        assertEq(target.balance, held);
        assertEq(SAFE.balance, value);
    }

    /// @dev Owner powers never reach a forced balance. Only issuance does, and it pays the treasury.
    function test_EveryOwnerActionLeavesAForcedCreditInPlace() public {
        uint256 id = _paper();
        vm.deal(address(paper), 5);
        vm.deal(address(tiles), 6);
        vm.startPrank(SAFE);
        paper.setCorrectionsURI(id, "x");
        tiles.setNeighbours(7, 63, _row());
        tiles.setAccountImplementation(address(new GoodAccount()));
        paper.transferOwnership(bob);
        tiles.renounceOwnership();
        vm.stopPrank();
        assertEq(address(paper).balance, 5);
        assertEq(address(tiles).balance, 6);
        assertEq(SAFE.balance, PRICE);
    }

    function test_FreeEditionAcceptsOnlyZeroAndStillClearsForcedCredit() public {
        paper = new EinPaperProofNFT(SAFE, 0);
        tiles = new EinTileBaseV2(SAFE, 0);
        bytes memory wrong = abi.encodeWithSelector(EinCollection.WrongPrice.selector, 0, 1);
        vm.expectRevert(wrong);
        paper.mint{value: 1}(alice, _id(ROOT), _proof(), PACK, "");
        vm.expectRevert(wrong);
        tiles.mint{value: 1}(alice, 7, 0, 1);
        _verify(alice, _proof(), PACK, "");
        paper.mint(alice, _id(ROOT), _proof(), PACK, "");
        tiles.mint(alice, 7, 0, 1);
        assertEq(SAFE.balance, 0);
        _configure(7);
        vm.deal(address(tiles), 9);
        vm.prank(alice);
        tiles.expand(8, 1, 92);
        assertEq(SAFE.balance, 9);
        assertEq(address(tiles).balance, 0);
    }

    function test_LargestPriceIsReportedExactly() public {
        paper = new EinPaperProofNFT(SAFE, type(uint256).max);
        vm.expectRevert(abi.encodeWithSelector(EinCollection.WrongPrice.selector, type(uint256).max, PRICE));
        paper.mint{value: PRICE}(alice, _id(ROOT), _proof(), PACK, "");
    }

    function test_RoyaltyAtEveryRemainderBesideTheMaximum() public view {
        uint256 max = type(uint256).max;
        for (uint256 i; i < 101; ++i) {
            uint256 sale = max - i;
            // Long division of the 10,000ths, which cannot overflow.
            uint256 expected = (sale / 10_000) * 200 + (sale % 10_000) * 200 / 10_000;
            (address to, uint256 amount) = paper.royaltyInfo(i, sale);
            assertEq(to, SAFE);
            assertEq(amount, expected);
            (to, amount) = tiles.royaltyInfo(max - i, sale);
            assertEq(to, SAFE);
            assertEq(amount, expected);
        }
    }

    // ---- hooks ----

    function test_ReceiverRevertDataReachesTheMinter() public {
        address loud = address(new LoudReceiver());
        vm.expectRevert(abi.encodeWithSelector(LoudReceiver.Declined.selector, 8));
        tiles.mint{value: PRICE}(loud, 7, 0, 1);
        _verify(loud, _proof(), PACK, "");
        vm.expectRevert(abi.encodeWithSelector(LoudReceiver.Declined.selector, _id(ROOT)));
        paper.mint{value: PRICE}(loud, _id(ROOT), _proof(), PACK, "");
        assertEq(tiles.totalSupply() + paper.totalSupply() + SAFE.balance, 0);
    }

    function test_ReceiverMayForwardItsTokenInsideTheHookWithoutBreakingSettlement() public {
        Actor actor = new Actor();
        actor.plan(
            address(tiles), 0, abi.encodeWithSelector(tiles.transferFrom.selector, address(actor), bob, uint256(8))
        );
        tiles.mint{value: PRICE}(address(actor), 7, 0, 1);
        assertTrue(actor.ok());
        _assertTile(7, 0, 1, bob);
        assertEq(tiles.totalSupply(), 1);
        assertEq(tiles.balanceOf(address(actor)), 0);
        assertEq(SAFE.balance, PRICE);
    }

    function test_HolderGivingAwayTheParentDuringExpansionKeepsOnlyTheChild() public {
        Actor actor = new Actor();
        vm.deal(address(actor), PRICE);
        tiles.mint{value: PRICE}(address(actor), 7, 0, 1);
        _configure(7);
        actor.plan(
            address(tiles), 0, abi.encodeWithSelector(tiles.transferFrom.selector, address(actor), bob, uint256(8))
        );
        vm.prank(address(actor));
        tiles.expand{value: PRICE}(8, 1, 92);
        assertTrue(actor.ok());
        _assertTile(7, 0, 3, bob);
        _assertTile(92, 8, 1, address(actor));
    }

    function test_NestedMintInTheOtherCollectionSettlesBoth() public {
        Actor actor = new Actor();
        vm.deal(address(actor), PRICE);
        actor.plan(address(tiles), PRICE, abi.encodeCall(IEinTileBaseV2.mint, (bob, 7, 0, 1)));
        _verify(address(actor), _proof(), PACK, "");
        paper.mint{value: PRICE}(address(actor), _id(ROOT), _proof(), PACK, "");
        assertTrue(actor.ok());
        _assertTile(7, 0, 1, bob);
        assertEq(SAFE.balance, 2 * PRICE);
        assertEq(address(paper).balance + address(tiles).balance, 0);
    }

    function test_TreasuryCannotReenterFromExpansionNorBindAnAccountMidMint() public {
        _root(7);
        _configure(7);
        vm.etch(SAFE, type(Actor).runtimeCode);
        Actor house = Actor(payable(SAFE));
        house.plan(address(tiles), PRICE, abi.encodeCall(IEinTileBaseV2.mint, (bob, 0, 0, 1)));
        vm.prank(alice);
        tiles.expand{value: PRICE}(8, 1, 92);
        _assertBlocked(house);
        address good = address(new GoodAccount());
        house.plan(address(tiles), 0, abi.encodeCall(EinTileBaseV2.setAccountImplementation, (good)));
        _root(11);
        _assertBlocked(house);
        assertFalse(tiles.occupied(0));
        vm.expectRevert(EinTileBaseV2.AccountNotConfigured.selector);
        tiles.accountImplementation();
        assertEq(SAFE.balance, 3 * PRICE);
    }

    function _assertBlocked(Actor actor) private view {
        assertTrue(actor.ran());
        assertFalse(actor.ok());
        assertEq(actor.result(), abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector));
    }

    // ---- expansion ----

    /// @dev Any order of the five slots, with the parent changing hands between them.
    function testFuzz_AnyExpansionOrderFillsExactlySixBits(uint256 seed) public {
        _root(41);
        _configure(41);
        uint8[5] memory order = [uint8(1), 2, 3, 4, 5];
        for (uint256 i = 4; i > 0; --i) {
            uint256 j = (seed >> (i * 8)) % (i + 1);
            (order[i], order[j]) = (order[j], order[i]);
        }
        address holder = alice;
        uint8 last = 1;
        for (uint256 i; i < 5; ++i) {
            vm.prank(holder);
            tiles.expand{value: PRICE}(42, order[i], _row()[order[i]]);
            (,, uint8 mask) = tiles.tile(42);
            assertEq(mask & last, last, "a consumed slot reopened");
            assertEq(mask ^ last, uint8(1) << order[i], "exactly the requested bit changes");
            last = mask;
            if ((seed >> i) & 1 == 1) {
                address next = holder == alice ? bob : alice;
                vm.prank(holder);
                tiles.transferFrom(holder, next, 42);
                holder = next;
            }
        }
        assertEq(last, 63);
        for (uint256 slot; slot < 256; ++slot) {
            vm.prank(holder);
            vm.expectRevert(
                slot == 0 || slot > 5 ? EinTileBaseV2.InvalidSlot.selector : EinTileBaseV2.SlotTaken.selector
            );
            tiles.expand{value: PRICE}(42, uint8(slot), 500);
        }
        assertEq(tiles.totalSupply(), 6);
        assertEq(SAFE.balance, 6 * PRICE);
    }

    function test_BundledOnlyRowOffersNoExpansion() public {
        _root(7);
        uint64[] memory only = new uint64[](1);
        only[0] = 5;
        vm.prank(SAFE);
        tiles.setNeighbours(7, 1, only);
        vm.startPrank(alice);
        for (uint8 slot = 1; slot < 6; ++slot) {
            vm.expectRevert(EinTileBaseV2.NotNeighbour.selector);
            tiles.expand{value: PRICE}(8, slot, slot == 1 ? 5 : 0);
        }
        vm.stopPrank();
        _assertTile(7, 0, 1, alice);
    }

    function test_ParentCannotBeReissuedAsItsOwnDescendant() public {
        _root(7);
        _configure(7);
        vm.prank(alice);
        tiles.expand{value: PRICE}(8, 1, 92);
        uint64[] memory back = new uint64[](2);
        (back[0], back[1]) = (3, 7);
        vm.prank(SAFE);
        tiles.setNeighbours(92, 3, back);
        vm.prank(alice);
        vm.expectRevert(EinTileBaseV2.TileOccupied.selector);
        tiles.expand{value: PRICE}(93, 1, 7);
        _assertTile(7, 0, 3, alice);
        _assertTile(92, 8, 1, alice);
    }

    function test_EmptyRowsAndEmptyArraysAreRejected() public {
        vm.startPrank(SAFE);
        for (uint256 present; present < 256; ++present) {
            vm.expectRevert(EinTileBaseV2.InvalidNeighbours.selector);
            tiles.setNeighbours(7, uint8(present), new uint64[](0));
        }
        vm.stopPrank();
        (uint8 stored,) = tiles.neighbourhood(7);
        assertEq(stored, 0);
    }

    // ---- control ----

    function test_ImplementationsThatFailErc165CanBeCorrectedAfterwards() public {
        for (uint8 kind; kind < 4; ++kind) {
            address bad = address(new BadAccount(kind));
            vm.prank(SAFE);
            vm.expectRevert(EinTileBaseV2.InvalidImplementation.selector);
            tiles.setAccountImplementation(bad);
        }
        address good = address(new GoodAccount());
        vm.prank(SAFE);
        tiles.setAccountImplementation(good);
        assertEq(tiles.accountImplementation(), good);
    }

    function test_RenouncedOwnerFreezesConfigurationButNotIssuance() public {
        uint256 id = _paper();
        vm.startPrank(SAFE);
        paper.renounceOwnership();
        tiles.renounceOwnership();
        vm.expectRevert(_unauthorized(SAFE));
        paper.setCorrectionsURI(id, "late");
        vm.expectRevert(_unauthorized(SAFE));
        tiles.setNeighbours(7, 63, _row());
        vm.expectRevert(_unauthorized(SAFE));
        tiles.setAccountImplementation(address(paper));
        vm.stopPrank();
        _root(7);
        assertEq(SAFE.balance, 2 * PRICE);
        (address to,) = tiles.royaltyInfo(8, 1 ether);
        assertEq(to, SAFE);
    }

    function test_CancelledHandoverCannotBeAccepted() public {
        vm.startPrank(SAFE);
        tiles.transferOwnership(bob);
        tiles.transferOwnership(address(0));
        vm.stopPrank();
        vm.prank(bob);
        vm.expectRevert(_unauthorized(bob));
        tiles.acceptOwnership();
        assertEq(tiles.owner(), SAFE);
    }

    function testFuzz_StrangersHaveNoOwnerPowers(address stranger) public {
        vm.assume(stranger != SAFE);
        uint256 id = _paper();
        vm.startPrank(stranger);
        vm.expectRevert(_unauthorized(stranger));
        paper.setCorrectionsURI(id, "forged");
        vm.expectRevert(_unauthorized(stranger));
        tiles.setNeighbours(7, 63, _row());
        vm.expectRevert(_unauthorized(stranger));
        tiles.setAccountImplementation(address(paper));
        vm.expectRevert(_unauthorized(stranger));
        paper.renounceOwnership();
        vm.stopPrank();
        assertEq(paper.correctionsURI(id), "");
    }
}
