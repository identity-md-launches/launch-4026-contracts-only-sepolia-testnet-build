// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixtures} from "../Fixtures.sol";
import {SequenceHandler} from "./SequenceHandler.sol";

contract CollectionsInvariantTest is Fixtures {
    SequenceHandler private handler;

    function setUp() public override {
        super.setUp();
        handler = new SequenceHandler(paper, tiles, SAFE, alice, bob);
        // All operations have live objects to target from the first randomized step.
        handler.publish(ROOT, keccak256("test pack"), 10, 0, true);
        handler.mintTile(0, true);
        handler.expand(0, 0);

        bytes4[] memory actions = new bytes4[](8);
        actions[0] = handler.publish.selector;
        actions[1] = handler.rejectPaper.selector;
        actions[2] = handler.correct.selector;
        actions[3] = handler.move.selector;
        actions[4] = handler.mintTile.selector;
        actions[5] = handler.expand.selector;
        actions[6] = handler.rejectExpansion.selector;
        actions[7] = handler.refusePayment.selector;
        targetContract(address(handler));
        targetSelector(FuzzSelector(address(handler), actions));
    }

    function invariant_NoCustodyExactProceedsAndRoyalties() public view {
        handler.assertAccounting();
    }

    function invariant_PaperIdsProofsOwnersAndCorrectionsMatchModel() public view {
        handler.assertPapers();
    }

    function invariant_TileBoundsOccupancyMasksLineageAndHoldersMatchModel() public view {
        handler.assertTiles();
    }
}
