// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC4906} from "@openzeppelin/contracts/interfaces/IERC4906.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IEinPaperProofNFT} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinPaperProofNFT} from "../src/EinPaperProofNFT.sol";
import {Fixtures} from "./Fixtures.sol";

contract PaperTest is Fixtures {
    function test_CorrectionsUpdateOnlyErrataAndEmit4906() public {
        uint256 id = _paper();
        assertEq(paper.ownerOf(id), alice);
        assertEq(paper.totalSupply(), 1);
        assertEq(paper.correctionsURI(id), "");
        assertEq(address(paper).balance, 0);
        assertEq(SAFE.balance, PRICE);

        vm.expectEmit(false, false, false, true, address(paper));
        emit IERC4906.MetadataUpdate(id);
        vm.prank(SAFE);
        paper.setCorrectionsURI(id, "ipfs://errata");
        assertEq(paper.correctionsURI(id), "ipfs://errata");

        vm.prank(alice);
        paper.safeTransferFrom(alice, bob, id);
        vm.prank(SAFE);
        paper.setCorrectionsURI(id, "ipfs://errata-2");
        assertEq(paper.ownerOf(id), bob);
        assertEq(paper.correctionsURI(id), "ipfs://errata-2");
        assertEq(abi.encode(paper.proofOf(id)), abi.encode(_proof()));
        assertEq(paper.packURI(id), PACK);
        assertEq(paper.tokenURI(id), PACK);
    }

    function test_MissingPaperHasNoMetadataAndCannotBePrewritten() public {
        uint256 id = _id(ROOT);
        bytes memory missing = abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id);
        vm.expectRevert(missing);
        paper.proofOf(id);
        vm.expectRevert(missing);
        paper.packURI(id);
        vm.expectRevert(missing);
        paper.tokenURI(id);
        vm.expectRevert(missing);
        paper.correctionsURI(id);
        vm.prank(SAFE);
        vm.expectRevert(missing);
        paper.setCorrectionsURI(id, "future");
    }

    function test_HolderOperatorAndPendingOwnerCannotWrite() public {
        uint256 id = _paper();
        vm.prank(alice);
        paper.approve(bob, id);
        vm.prank(SAFE);
        paper.transferOwnership(bob);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        paper.setCorrectionsURI(id, "holder");
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, bob));
        paper.setCorrectionsURI(id, "pending");
        assertEq(paper.correctionsURI(id), "");

        vm.prank(bob);
        paper.acceptOwnership();
        vm.prank(SAFE);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, SAFE));
        paper.setCorrectionsURI(id, "former");
        vm.prank(bob);
        paper.setCorrectionsURI(id, "accepted");
        assertEq(paper.correctionsURI(id), "accepted");
        assertEq(paper.treasury(), SAFE);
    }

    function testFuzz_AllProofFieldsAndUrisSurviveTransferAndDuplicateAttempt(
        IEinPaperProofNFT.Proof memory p,
        string memory pack,
        string memory errata
    ) public {
        uint256 id = _id(p.merkle);
        _verify(alice, p, pack, errata);
        vm.prank(bob);
        IEinPaperProofNFT(address(paper)).mint{value: PRICE}(alice, id, p, pack, errata);
        assertEq(paper.correctionsURI(id), errata);
        vm.prank(alice);
        paper.transferFrom(alice, bob, id);
        vm.prank(SAFE);
        paper.setCorrectionsURI(id, "revised");
        IEinPaperProofNFT.Proof memory altered = _proof();
        altered.merkle = p.merkle;
        altered.lean = ~p.lean;
        vm.expectRevert(EinPaperProofNFT.PaperAlreadyMinted.selector);
        paper.mint{value: PRICE}(alice, id, altered, "replacement", "overwrite");

        assertEq(abi.encode(paper.proofOf(id)), abi.encode(p));
        assertEq(paper.tokenURI(id), pack);
        assertEq(paper.correctionsURI(id), "revised");
        assertEq(paper.ownerOf(id), bob);
        assertEq(paper.totalSupply(), 1);
        assertEq(SAFE.balance, PRICE);
        assertEq(address(paper).balance, 0);
    }

    function testFuzz_RejectWrongIdBeforeOrAfterMint(bytes32 merkle, uint256 difference) public {
        IEinPaperProofNFT.Proof memory p = _proof();
        p.merkle = merkle;
        uint256 id = _id(merkle);
        uint256 wrong = id ^ (difference == 0 ? 1 : difference);
        vm.expectRevert(EinPaperProofNFT.WrongTokenId.selector);
        paper.mint{value: PRICE}(alice, wrong, p, PACK, "");
        assertEq(paper.totalSupply(), 0);
        _verify(alice, p, PACK, "");
        vm.expectRevert(EinPaperProofNFT.WrongTokenId.selector);
        paper.mint{value: PRICE}(alice, wrong, p, PACK, "");
        paper.mint{value: PRICE}(alice, id, p, PACK, "");
        vm.expectRevert(EinPaperProofNFT.WrongTokenId.selector);
        paper.mint{value: PRICE}(bob, wrong, p, PACK, "");
        assertEq(paper.totalSupply(), 1);
        assertEq(SAFE.balance, PRICE);
    }
}
