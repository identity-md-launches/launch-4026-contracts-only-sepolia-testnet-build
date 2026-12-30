// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Vm} from "forge-std/Vm.sol";
import {IEinPaperProofNFT, IEinTileBaseV2} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinCollection} from "../src/EinCollection.sol";
import {Fixtures} from "./Fixtures.sol";

contract RejectPayment {
    receive() external payable {
        revert();
    }
}

/// @dev Model an unsolicited credit during treasury execution without deploying a destructive contract.
contract CreditDuringPayment {
    receive() external payable {
        Vm(address(uint160(uint256(keccak256("hevm cheat code"))))).deal(msg.sender, 1);
    }
}

contract CallbackProbe is IERC721Receiver {
    bytes private _payload;
    uint256 private _price;
    bool public attempted;
    bool public succeeded;
    bytes public reason;
    bool public rejectToken;

    function arm(bytes calldata data, uint256 price) external {
        _payload = data;
        _price = price;
        attempted = false;
    }

    function refuseTokens() external {
        rejectToken = true;
    }

    function _probe() private {
        if (_payload.length == 0 || attempted) return;
        attempted = true;
        (succeeded, reason) = msg.sender.call{value: _price}(_payload);
    }

    receive() external payable {
        _probe();
    }

    function onERC721Received(address, address, uint256 id, bytes calldata) external returns (bytes4) {
        require(EinCollection(payable(msg.sender)).ownerOf(id) == address(this));
        if (rejectToken) return bytes4(0);
        _probe();
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract PaymentsTest is Fixtures {
    function test_ExactPriceBoundaries() public {
        _checkWrongPrice(0);
        _checkWrongPrice(PRICE - 1);
        _checkWrongPrice(PRICE + 1);
    }

    function testFuzz_AllPaidEntrypointsRejectAnyOtherPrice(uint96 payment) public {
        vm.assume(payment != PRICE);
        _checkWrongPrice(payment);
    }

    function _checkWrongPrice(uint256 payment) private {
        vm.deal(alice, type(uint128).max);
        if (tiles.totalSupply() == 0) {
            _root(7);
            _configure(7);
        }
        bytes memory wrong = abi.encodeWithSelector(EinCollection.WrongPrice.selector, PRICE, uint256(payment));
        uint256 before = alice.balance;
        vm.startPrank(alice);
        vm.expectRevert(wrong);
        paper.mint{value: payment}(alice, _id(ROOT), _proof(), PACK, "");
        vm.expectRevert(wrong);
        tiles.mint{value: payment}(alice, 11, 0, 1);
        vm.expectRevert(wrong);
        tiles.expand{value: payment}(8, 1, 92);
        vm.stopPrank();
        assertEq(paper.totalSupply(), 0);
        assertEq(tiles.totalSupply(), 1);
        assertEq(before, alice.balance);
        assertEq(SAFE.balance, PRICE);
        assertEq(address(paper).balance + address(tiles).balance, 0);
        _assertTile(7, 0, 1, alice);
    }

    function _rejectRaw(address target, bytes memory data, uint256 amount) private {
        (bool success, bytes memory reason) = target.call{value: amount}(data);
        assertFalse(success);
        assertEq(reason, abi.encodeWithSelector(EinCollection.DirectPaymentRejected.selector));
        assertEq(target.balance, 0);
    }

    function test_ReceiveAndUnknownSelectorsAlwaysRevert() public {
        _rejectRaw(address(paper), "", 0);
        _rejectRaw(address(paper), "", PRICE);
        _rejectRaw(address(paper), hex"ff", 1);
        _rejectRaw(address(paper), hex"ffffffff", 0);
        _rejectRaw(address(tiles), "", 0);
        _rejectRaw(address(tiles), "", PRICE);
        _rejectRaw(address(tiles), hex"ff", 1);
        _rejectRaw(address(tiles), hex"ffffffff", 0);
        assertEq(SAFE.balance, 0);
    }

    function test_UnsolicitedCreditsCannotBlockMintOrExpansion() public {
        vm.deal(address(paper), 7);
        vm.deal(address(tiles), 8);
        _paper();
        uint256 id = _root(7);
        assertEq(SAFE.balance, 2 * PRICE + 15);
        assertEq(address(paper).balance, 0);
        assertEq(address(tiles).balance, 0);
        _configure(7);
        vm.deal(address(tiles), 9);
        vm.prank(alice);
        tiles.expand{value: PRICE}(id, 1, 92);
        assertEq(address(tiles).balance, 0);
        assertEq(SAFE.balance, 3 * PRICE + 24);
    }

    function test_CreditDuringSettlementRejectsMintAndRetryCanClearDust() public {
        _verify(alice, _proof(), PACK, "");
        vm.etch(SAFE, type(CreditDuringPayment).runtimeCode);
        uint256 before = address(this).balance;
        vm.expectRevert(EinCollection.TreasuryPaymentFailed.selector);
        paper.mint{value: PRICE}(alice, _id(ROOT), _proof(), PACK, "");
        assertEq(paper.totalSupply(), 0);
        assertEq(address(this).balance, before);
        assertEq(SAFE.balance, 0);

        // vm.deal can outlive an EVM revert. The next mint must forward any such unsolicited credit.
        uint256 credit = address(paper).balance;
        vm.etch(SAFE, "");
        _paper();
        assertEq(SAFE.balance, PRICE + credit);
        assertEq(address(paper).balance, 0);
    }

    function test_TreasuryRejectionRollsBackProofRootChildMaskSupplyAndPayment() public {
        uint256 token = _root(7);
        _configure(7);
        _verify(alice, _proof(), PACK, "");
        vm.etch(SAFE, type(RejectPayment).runtimeCode);
        uint256 before = alice.balance;
        vm.startPrank(alice);
        vm.expectRevert(EinCollection.TreasuryPaymentFailed.selector);
        paper.mint{value: PRICE}(alice, _id(ROOT), _proof(), PACK, "");
        vm.expectRevert(EinCollection.TreasuryPaymentFailed.selector);
        tiles.mint{value: PRICE}(alice, 3, 0, 1);
        vm.expectRevert(EinCollection.TreasuryPaymentFailed.selector);
        tiles.expand{value: PRICE}(token, 1, 92);
        vm.stopPrank();
        assertEq(paper.totalSupply(), 0);
        assertEq(tiles.totalSupply(), 1);
        assertEq(before, alice.balance);
        assertFalse(tiles.occupied(92) || tiles.occupied(3));
        _assertTile(7, 0, 1, alice);
        assertEq(SAFE.balance, PRICE);
        assertEq(address(paper).balance + address(tiles).balance, 0);
        vm.etch(SAFE, "");
        _paper();
        _root(3);
        vm.prank(alice);
        tiles.expand{value: PRICE}(token, 1, 92);
        assertEq(SAFE.balance, 4 * PRICE);
    }

    function test_RejectedERC721DeliveryLeavesNothingReserved() public {
        bytes memory invalid = abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(this));
        _verify(address(this), _proof(), PACK, "");
        vm.expectRevert(invalid);
        paper.mint{value: PRICE}(address(this), _id(ROOT), _proof(), PACK, "");
        vm.expectRevert(invalid);
        tiles.mint{value: PRICE}(address(this), 7, 0, 1);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0)));
        tiles.mint{value: PRICE}(address(0), 7, 0, 1);
        _verify(address(0), _proof(), PACK, "");
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(0)));
        paper.mint{value: PRICE}(address(0), _id(ROOT), _proof(), PACK, "");
        assertEq(paper.totalSupply() + tiles.totalSupply(), 0);
        assertEq(SAFE.balance, 0);

        CallbackProbe holder = new CallbackProbe();
        tiles.mint{value: PRICE}(address(holder), 7, 0, 1);
        _configure(7);
        holder.refuseTokens();
        vm.deal(address(holder), PRICE);
        vm.prank(address(holder));
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, address(holder)));
        tiles.expand{value: PRICE}(8, 1, 92);
        assertFalse(tiles.occupied(92));
        _assertTile(7, 0, 1, address(holder));
        assertEq(SAFE.balance, PRICE);
        _paper();
        assertEq(SAFE.balance, 2 * PRICE);
    }

    function _assertGuarded(CallbackProbe probe) private view {
        assertTrue(probe.attempted());
        assertFalse(probe.succeeded());
        assertEq(probe.reason(), abi.encodeWithSelector(ReentrancyGuard.ReentrancyGuardReentrantCall.selector));
    }

    function _nextPaper() private view returns (bytes memory) {
        IEinPaperProofNFT.Proof memory p = _proof();
        p.merkle = keccak256("different root");
        return abi.encodeCall(IEinPaperProofNFT.mint, (alice, _id(p.merkle), p, PACK, ""));
    }

    function test_ReceiverCannotNestPaperMintOrExpandDuringTileMintOrExpansion() public {
        CallbackProbe receiver = new CallbackProbe();
        vm.deal(address(receiver), 4 * PRICE);
        receiver.arm(_nextPaper(), PRICE);
        _verify(address(receiver), _proof(), PACK, "");
        paper.mint{value: PRICE}(address(receiver), _id(ROOT), _proof(), PACK, "");
        _assertGuarded(receiver);
        assertEq(paper.totalSupply(), 1);
        _configure(7);
        receiver.arm(abi.encodeCall(IEinTileBaseV2.expand, (8, 1, 92)), PRICE);
        tiles.mint{value: PRICE}(address(receiver), 7, 0, 1);
        _assertGuarded(receiver);
        _assertTile(7, 0, 1, address(receiver));

        receiver.arm(abi.encodeCall(IEinTileBaseV2.expand, (8, 2, 0)), PRICE);
        vm.prank(address(receiver));
        tiles.expand{value: PRICE}(8, 1, 92);
        _assertGuarded(receiver);
        _assertTile(7, 0, 3, address(receiver));
        assertFalse(tiles.occupied(0));
        assertEq(tiles.totalSupply(), 2);
        assertEq(SAFE.balance, 3 * PRICE);
    }

    function test_TreasuryCannotReenterEitherCollectionDuringSettlement() public {
        vm.etch(SAFE, type(CallbackProbe).runtimeCode);
        CallbackProbe treasury = CallbackProbe(payable(SAFE));
        treasury.arm(_nextPaper(), PRICE);
        _paper();
        _assertGuarded(treasury);
        treasury.arm(abi.encodeCall(IEinTileBaseV2.mint, (bob, 17, 0, 1)), PRICE);
        _root(7);
        _assertGuarded(treasury);
        assertFalse(tiles.occupied(17));
        assertEq(paper.totalSupply(), 1);
        assertEq(tiles.totalSupply(), 1);
        assertEq(SAFE.balance, 2 * PRICE);
        assertEq(address(paper).balance + address(tiles).balance, 0);
    }
}
