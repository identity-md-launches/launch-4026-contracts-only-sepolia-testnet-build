// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {IEinPaperProofNFT} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinPaperProofNFT} from "../src/EinPaperProofNFT.sol";
import {Fixtures} from "./Fixtures.sol";

/// @dev A root is public before its mint. These tests cover who decides the permanent record of that root.
contract PaperVerificationTest is Fixtures {
    string internal constant ERRATA = "ipfs://errata-0";
    address internal mallory = makeAddr("Mallory");

    function setUp() public override {
        super.setUp();
        vm.deal(mallory, 100 ether);
    }

    function _forged() private pure returns (IEinPaperProofNFT.Proof memory) {
        return IEinPaperProofNFT.Proof(ROOT, bytes32(0), bytes32(0), 0, 255);
    }

    function _assertNothingIssued(uint256 id) private {
        assertEq(paper.totalSupply(), 0);
        assertEq(SAFE.balance, 0);
        assertEq(address(paper).balance, 0);
        assertEq(mallory.balance, 100 ether);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id));
        paper.ownerOf(id);
    }

    function test_UnverifiedPublicRootCannotBeTakenByFirstCaller() public {
        uint256 id = _id(ROOT);
        assertEq(paper.verifiedCommitment(ROOT), bytes32(0));
        vm.startPrank(mallory);
        vm.expectRevert(EinPaperProofNFT.PaperNotVerified.selector);
        paper.mint{value: PRICE}(alice, id, _forged(), "ipfs://junk", "ipfs://fake-errata");
        vm.expectRevert(EinPaperProofNFT.PaperNotVerified.selector);
        paper.mint{value: PRICE}(mallory, id, _proof(), PACK, "");
        vm.stopPrank();
        _assertNothingIssued(id);
    }

    function test_ForgedRecordIsRefusedAndTheGenuineOneIsStillRecorded() public {
        uint256 id = _id(ROOT);
        _verify(alice, _proof(), PACK, ERRATA);

        vm.startPrank(mallory);
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(alice, id, _forged(), "ipfs://junk", "ipfs://fake-errata");
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(alice, id, _forged(), PACK, ERRATA);
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(alice, id, _proof(), "ipfs://junk", ERRATA);
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(alice, id, _proof(), PACK, "ipfs://fake-errata");
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(alice, id, _proof(), PACK, "");
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(mallory, id, _proof(), PACK, ERRATA);
        vm.stopPrank();
        _assertNothingIssued(id);

        vm.prank(alice);
        paper.mint{value: PRICE}(alice, id, _proof(), PACK, ERRATA);
        assertEq(paper.ownerOf(id), alice);
        assertEq(abi.encode(paper.proofOf(id)), abi.encode(_proof()));
        assertEq(paper.packURI(id), PACK);
        assertEq(paper.tokenURI(id), PACK);
        assertEq(paper.correctionsURI(id), ERRATA);
        assertEq(SAFE.balance, PRICE);
        assertEq(address(paper).balance, 0);
    }

    /// @dev Copying a pending mint changes who paid and nothing else.
    function test_FrontRunnerCanOnlyPayForTheVerifiedEdition() public {
        uint256 id = _id(ROOT);
        _verify(alice, _proof(), PACK, ERRATA);
        vm.prank(mallory);
        paper.mint{value: PRICE}(alice, id, _proof(), PACK, ERRATA);
        assertEq(mallory.balance, 100 ether - PRICE);
        assertEq(paper.ownerOf(id), alice);
        assertEq(abi.encode(paper.proofOf(id)), abi.encode(_proof()));
        assertEq(paper.packURI(id), PACK);
        assertEq(paper.correctionsURI(id), ERRATA);

        vm.prank(alice);
        vm.expectRevert(EinPaperProofNFT.PaperAlreadyMinted.selector);
        paper.mint{value: PRICE}(alice, id, _proof(), PACK, ERRATA);
        assertEq(alice.balance, 100 ether);
        assertEq(paper.totalSupply(), 1);
        assertEq(SAFE.balance, PRICE);
    }

    function test_OnlyCurrentOwnerVerifiesAndEachWriteIsLogged() public {
        bytes32 commitment = paper.paperCommitment(alice, _proof(), PACK, ERRATA);
        address[3] memory outsiders = [alice, mallory, address(this)];
        for (uint256 i; i < outsiders.length; ++i) {
            vm.prank(outsiders[i]);
            vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, outsiders[i]));
            paper.verifyPaper(ROOT, commitment);
        }
        vm.prank(SAFE);
        paper.transferOwnership(bob);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        paper.verifyPaper(ROOT, commitment);
        assertEq(paper.verifiedCommitment(ROOT), bytes32(0));

        vm.expectEmit(true, false, false, true, address(paper));
        emit EinPaperProofNFT.PaperVerified(ROOT, commitment);
        vm.prank(SAFE);
        paper.verifyPaper(ROOT, commitment);
        assertEq(paper.verifiedCommitment(ROOT), commitment);

        vm.prank(bob);
        paper.acceptOwnership();
        vm.prank(SAFE);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, SAFE));
        paper.verifyPaper(ROOT, bytes32(0));
        // A commitment made by the former owner stays valid, and proceeds stay with the treasury.
        paper.mint{value: PRICE}(alice, _id(ROOT), _proof(), PACK, ERRATA);
        assertEq(SAFE.balance, PRICE);
    }

    function test_OwnerMayCorrectOrWithdrawBeforeMintAndNeverAfter() public {
        uint256 id = _id(ROOT);
        IEinPaperProofNFT.Proof memory typo = _proof();
        typo.theorems = 11;
        _verify(alice, typo, PACK, "");
        _verify(alice, _proof(), PACK, "");
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(alice, id, typo, PACK, "");

        vm.expectEmit(true, false, false, true, address(paper));
        emit EinPaperProofNFT.PaperVerified(ROOT, bytes32(0));
        vm.prank(SAFE);
        paper.verifyPaper(ROOT, bytes32(0));
        vm.expectRevert(EinPaperProofNFT.PaperNotVerified.selector);
        paper.mint{value: PRICE}(alice, id, _proof(), PACK, "");

        _verify(alice, _proof(), PACK, "");
        bytes32 commitment = paper.verifiedCommitment(ROOT);
        paper.mint{value: PRICE}(alice, id, _proof(), PACK, "");

        vm.startPrank(SAFE);
        vm.expectRevert(EinPaperProofNFT.PaperAlreadyMinted.selector);
        paper.verifyPaper(ROOT, keccak256("replacement"));
        vm.expectRevert(EinPaperProofNFT.PaperAlreadyMinted.selector);
        paper.verifyPaper(ROOT, bytes32(0));
        vm.expectRevert(EinPaperProofNFT.PaperAlreadyMinted.selector);
        paper.verifyPaper(ROOT, commitment);
        vm.stopPrank();
        assertEq(paper.verifiedCommitment(ROOT), commitment);
        assertEq(abi.encode(paper.proofOf(id)), abi.encode(_proof()));
        assertEq(paper.totalSupply(), 1);
    }

    function test_VerificationIsPerRootAndDoesNotCarryToAnother() public {
        _verify(alice, _proof(), PACK, "");
        IEinPaperProofNFT.Proof memory other = _proof();
        other.merkle = keccak256("another paper");
        vm.expectRevert(EinPaperProofNFT.PaperNotVerified.selector);
        paper.mint{value: PRICE}(alice, _id(other.merkle), other, PACK, "");
        // A commitment filed under the wrong root never matches a payload naming that root.
        bytes32 commitment = paper.verifiedCommitment(ROOT);
        vm.prank(SAFE);
        paper.verifyPaper(other.merkle, commitment);
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(alice, _id(other.merkle), other, PACK, "");
        assertEq(paper.totalSupply(), 0);
    }

    function test_RenouncedOwnerLeavesVerifiedRootsMintableAndClosesTheRest() public {
        _verify(alice, _proof(), PACK, "");
        IEinPaperProofNFT.Proof memory other = _proof();
        other.merkle = keccak256("another paper");
        bytes32 commitment = paper.paperCommitment(alice, other, PACK, "");
        vm.prank(SAFE);
        paper.renounceOwnership();
        vm.prank(SAFE);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, SAFE));
        paper.verifyPaper(other.merkle, commitment);
        vm.expectRevert(EinPaperProofNFT.PaperNotVerified.selector);
        paper.mint{value: PRICE}(alice, _id(other.merkle), other, PACK, "");
        paper.mint{value: PRICE}(alice, _id(ROOT), _proof(), PACK, "");
        assertEq(paper.totalSupply(), 1);
        assertEq(SAFE.balance, PRICE);
    }

    function testFuzz_CommitmentIsTheAbiEncodingOfTheWholeRecord(
        address to,
        IEinPaperProofNFT.Proof memory p,
        string memory pack,
        string memory errata
    ) public view {
        assertEq(paper.paperCommitment(to, p, pack, errata), keccak256(abi.encode(to, p, pack, errata)));
    }

    function testFuzz_ChangingAnyOneFieldIsRefused(
        IEinPaperProofNFT.Proof memory p,
        string memory pack,
        string memory errata,
        uint8 field,
        uint256 flip
    ) public {
        _verify(alice, p, pack, errata);
        IEinPaperProofNFT.Proof memory q = IEinPaperProofNFT.Proof(p.merkle, p.lean, p.imdTx, p.theorems, p.axiomClass);
        address to = alice;
        string memory pack2 = pack;
        string memory errata2 = errata;
        field = field % 7;
        bytes4 expected = EinPaperProofNFT.PaperMismatch.selector;
        if (field == 0) {
            // Another root is another edition, and that one has no commitment.
            q.merkle = p.merkle ^ bytes32(flip | 1);
            expected = EinPaperProofNFT.PaperNotVerified.selector;
        } else if (field == 1) {
            q.lean = p.lean ^ bytes32(flip | 1);
        } else if (field == 2) {
            q.imdTx = p.imdTx ^ bytes32(flip | 1);
        } else if (field == 3) {
            q.theorems = p.theorems ^ uint32(flip | 1);
        } else if (field == 4) {
            q.axiomClass = p.axiomClass ^ uint8(flip | 1);
        } else if (field == 5) {
            pack2 = string.concat(pack, "x");
        } else {
            errata2 = string.concat(errata, "x");
        }
        vm.startPrank(mallory);
        vm.expectRevert(expected);
        paper.mint{value: PRICE}(to, _id(q.merkle), q, pack2, errata2);
        vm.expectRevert(EinPaperProofNFT.PaperMismatch.selector);
        paper.mint{value: PRICE}(mallory, _id(p.merkle), p, pack, errata);
        vm.stopPrank();
        assertEq(paper.totalSupply(), 0);
        assertEq(mallory.balance, 100 ether);

        paper.mint{value: PRICE}(alice, _id(p.merkle), p, pack, errata);
        assertEq(abi.encode(paper.proofOf(_id(p.merkle))), abi.encode(p));
        assertEq(paper.packURI(_id(p.merkle)), pack);
        assertEq(paper.correctionsURI(_id(p.merkle)), errata);
        assertEq(paper.ownerOf(_id(p.merkle)), alice);
        assertEq(SAFE.balance, PRICE);
        assertEq(address(paper).balance, 0);
    }
}
