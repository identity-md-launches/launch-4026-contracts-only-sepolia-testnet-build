// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixtures} from "../Fixtures.sol";
import {AdversarialHandler} from "./AdversarialHandler.sol";

/// @notice Random sequences with hostile receivers, a treasury that re-enters and sometimes refuses, forced ETH,
///         moving ownership and incrementally published rows.
contract AdversarialInvariantTest is Fixtures {
    AdversarialHandler private handler;

    function setUp() public override {
        super.setUp();
        handler = new AdversarialHandler(paper, tiles, SAFE);
        // Most rows are public from the start, or most sequences would end before an expansion is possible.
        for (uint256 i; i < 40; ++i) {
            handler.publishRow(i % 17, i, true);
        }
        // Likewise most roots have a verified record, or a paper could seldom be minted.
        for (uint256 i; i < 10; ++i) {
            handler.verifyPaper(i, _seed("verify", i), bytes32(i), uint32(i), uint8(i), true);
        }
        bytes4[] memory actions = new bytes4[](16);
        actions[0] = handler.mintPaper.selector;
        actions[1] = handler.mintTile.selector;
        actions[2] = handler.expand.selector;
        actions[3] = handler.publishRow.selector;
        actions[4] = handler.correct.selector;
        actions[5] = handler.transfer.selector;
        actions[6] = handler.setFlags.selector;
        actions[7] = handler.handOver.selector;
        actions[8] = handler.forceCredit.selector;
        actions[9] = handler.setTreasuryRefuses.selector;
        actions[10] = handler.sendEther.selector;
        // Expansion needs a published row, a minted parent and a free child, so draw its parts more often.
        actions[11] = handler.expand.selector;
        actions[12] = handler.expand.selector;
        actions[13] = handler.publishRow.selector;
        actions[14] = handler.verifyPaper.selector;
        actions[15] = handler.mintPaper.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector(address(handler), actions));
    }

    /// forge-config: default.invariant.runs = 128
    function invariant_EveryWeiIsAtTheTreasuryOrIsAnUnsweptForcedCredit() public view {
        handler.assertConservation();
    }

    /// forge-config: default.invariant.runs = 128
    function invariant_NoCallbackDuringIssuanceEverIssuesAnotherToken() public view {
        handler.assertNoReentry();
    }

    /// forge-config: default.invariant.runs = 128
    function invariant_SupplyEqualsTokensHeld() public view {
        handler.assertSupplyIsHeldByActors();
    }

    /// forge-config: default.invariant.runs = 128
    function invariant_PapersKeepTheirRootProofAndPack() public view {
        handler.assertPapers();
    }

    /// forge-config: default.invariant.runs = 128
    function invariant_TilesFormAForestWithOneChildPerConsumedSlot() public view {
        handler.assertForest();
    }

    /// forge-config: default.invariant.runs = 128
    function invariant_RowsPriceTreasuryAndRoyaltyNeverChange() public view {
        handler.assertConfigurationIsPermanent();
    }

    function _seed(string memory label, uint256 i) private pure returns (uint256) {
        return uint256(keccak256(abi.encode(label, i)));
    }

    /// @dev A campaign proves nothing about an action that never succeeds or never fails, so show that ordinary
    ///      draws reach both outcomes of each, and check every property at the end of that one long sequence.
    function test_HandlerReachesSuccessAndFailureOfEveryAction() public {
        for (uint256 i; i < 150; ++i) {
            handler.publishRow(_seed("place", i), _seed("row", i), i % 5 != 0);
            handler.verifyPaper(i, _seed("t", i), bytes32(i), uint32(i), uint8(i), i % 5 != 0);
            handler.mintPaper(_seed("a", i), i, bytes32(i), uint32(i), uint8(i), _seed("b", i));
            if (i % 10 == 0) handler.mintTile(_seed("c", i), _seed("d", i), _seed("e", i));
            handler.expand(_seed("f", i), _seed("g", i), _seed("h", i), _seed("i", i));
            handler.correct(_seed("j", i), _seed("k", i), bytes32(i));
            handler.transfer(i % 2 == 0, _seed("l", i), _seed("m", i), i % 3 == 0);
            handler.setFlags(i % 2 == 0, _seed("n", i), _seed("o", i), i % 3 == 0, i % 5 == 0);
            handler.handOver(i % 2 == 0, _seed("p", i), i % 4 > 1);
            handler.forceCredit(i % 2 == 0, _seed("q", i));
            handler.setTreasuryRefuses(_seed("r", i));
            handler.sendEther(i % 2 == 0, i, _seed("s", i), abi.encode(i));
        }
        bytes32[9] memory names = [
            bytes32("mintPaper"),
            "mintTile",
            "expand",
            "publishRow",
            "correct",
            "transfer",
            "setFlags",
            "handOver",
            "verifyPaper"
        ];
        for (uint256 i; i < names.length; ++i) {
            assertGt(handler.succeeded(names[i]), 0, string(abi.encodePacked(names[i])));
            assertGt(handler.failed(names[i]), 0, string(abi.encodePacked(names[i])));
        }
        assertGt(handler.failed("sendEther"), 0);
        handler.assertConservation();
        handler.assertNoReentry();
        handler.assertSupplyIsHeldByActors();
        handler.assertPapers();
        handler.assertForest();
        handler.assertConfigurationIsPermanent();
    }
}
