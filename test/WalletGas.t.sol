// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {IEinPaperProofNFT, IEinTileBaseV2} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinCollection} from "../src/EinCollection.sol";
import {EinTileBaseV2} from "../src/EinTileBaseV2.sol";
import {Fixtures} from "./Fixtures.sol";
import {WalletGas} from "./helpers/WalletGas.sol";

/// @dev A treasury whose receipt has a cost and a visible trace, as a Safe's does.
contract LoggingHouse {
    event SafeReceived(address indexed sender, uint256 value);

    uint256 public receipts;

    receive() external payable {
        ++receipts;
        emit SafeReceived(msg.sender, msg.value);
    }
}

contract WorkingReceiver is IERC721Receiver {
    event Delivered(uint256 id);

    uint256 public last;

    function onERC721Received(address, address, uint256 id, bytes calldata) external returns (bytes4) {
        last = id;
        emit Delivered(id);
        return IERC721Receiver.onERC721Received.selector;
    }
}

/// @dev Answers ERC-165 honestly after burning close to the 30,000 gas the checker forwards per query.
contract ExpensiveAccount {
    function supportsInterface(bytes4 id) external view returns (bool) {
        uint256 start = gasleft();
        while (start - gasleft() < 27_000) {}
        return id == 0x01ffc9a7 || id == 0x6faff5f1;
    }
}

/// @notice Issuance catches a failed treasury call and a failed receiver hook, and account binding forwards a
///         fixed 30,000 gas. Each must do all of its work, or revert, at the gas a wallet sends.
contract WalletGasTest is Fixtures, WalletGas {
    WorkingReceiver private receiver;

    function setUp() public override {
        super.setUp();
        vm.etch(SAFE, type(LoggingHouse).runtimeCode);
        receiver = new WorkingReceiver();
        vm.deal(address(receiver), 10 ether);
    }

    function _paperCall(address to) private pure returns (bytes memory) {
        return abi.encodeCall(IEinPaperProofNFT.mint, (to, _id(ROOT), _proof(), PACK, "ipfs://errata"));
    }

    function test_PaperMint() public {
        _verify(alice, _proof(), PACK, "ipfs://errata");
        assertSameAtWalletGas(alice, address(paper), PRICE, _paperCall(alice));
        _verify(address(receiver), _proof(), PACK, "ipfs://errata");
        assertSameAtWalletGas(alice, address(paper), PRICE, _paperCall(address(receiver)));
    }

    function test_TileMint() public {
        assertSameAtWalletGas(alice, address(tiles), PRICE, abi.encodeCall(IEinTileBaseV2.mint, (alice, 7, 0, 1)));
        assertSameAtWalletGas(
            alice, address(tiles), PRICE, abi.encodeCall(IEinTileBaseV2.mint, (address(receiver), 7, 0, 1))
        );
    }

    function test_ExpandByWalletAndByContractHolder() public {
        _root(7);
        _configure(7);
        bytes memory data = abi.encodeCall(IEinTileBaseV2.expand, (8, 1, 92));
        assertSameAtWalletGas(alice, address(tiles), PRICE, data);
        vm.prank(alice);
        tiles.transferFrom(alice, address(receiver), 8);
        assertSameAtWalletGas(address(receiver), address(tiles), PRICE, data);
    }

    function test_MintThatAlsoForwardsAForcedCredit() public {
        vm.deal(address(tiles), 3 ether);
        assertSameAtWalletGas(alice, address(tiles), PRICE, abi.encodeCall(IEinTileBaseV2.mint, (alice, 7, 0, 1)));
    }

    function test_BindingAnAccountThatNeedsNearlyTheWholeAllowance() public {
        address implementation = address(new ExpensiveAccount());
        assertSameAtWalletGas(
            SAFE, address(tiles), abi.encodeCall(EinTileBaseV2.setAccountImplementation, (implementation))
        );
    }

    function test_SafeTransferToContract() public {
        _root(7);
        vm.prank(alice);
        tiles.setFlags(8, true, true);
        assertSameAtWalletGas(
            alice,
            address(tiles),
            abi.encodeWithSignature("safeTransferFrom(address,address,uint256)", alice, address(receiver), 8)
        );
    }

    /// @dev Stronger than the wallet limit alone: at every limit issuance is complete or has no effect.
    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_IssuanceIsAllOrNothingAtAnyGas(uint256 gasLimit) public {
        gasLimit = bound(gasLimit, 25_000, 400_000);
        _root(7);
        _configure(7);
        uint256 beforeAlice = alice.balance;
        vm.prank(alice);
        (bool ok,) = address(tiles).call{gas: gasLimit, value: PRICE}(abi.encodeCall(IEinTileBaseV2.expand, (8, 1, 92)));
        assertEq(address(tiles).balance, 0);
        assertEq(tiles.occupied(92), ok);
        assertEq(tiles.totalSupply(), ok ? 2 : 1);
        assertEq(SAFE.balance, ok ? 2 * PRICE : PRICE);
        assertEq(LoggingHouse(payable(SAFE)).receipts(), ok ? 2 : 1);
        assertEq(beforeAlice - alice.balance, ok ? PRICE : 0);
        (,, uint8 mask) = tiles.tile(8);
        assertEq(mask, ok ? 3 : 1);
        if (ok) _assertTile(92, 8, 1, alice);
    }

    function test_GasFuzzRangeReachesBothOutcomes() public {
        _root(7);
        _configure(7);
        bytes memory data = abi.encodeCall(IEinTileBaseV2.expand, (8, 1, 92));
        vm.prank(alice);
        (bool ok,) = address(tiles).call{gas: 25_000, value: PRICE}(data);
        assertFalse(ok);
        vm.prank(alice);
        (ok,) = address(tiles).call{gas: 400_000, value: PRICE}(data);
        assertTrue(ok);
        assertEq(EinCollection(tiles).ownerOf(93), alice);
    }
}
