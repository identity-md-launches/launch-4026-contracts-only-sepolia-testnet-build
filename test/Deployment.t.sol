// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {EinCollection} from "../src/EinCollection.sol";
import {EinPaperProofNFT} from "../src/EinPaperProofNFT.sol";
import {EinTileBaseV2} from "../src/EinTileBaseV2.sol";

/// @dev Local rehearsal only. Both nonpayable constructors execute inside a single factory call.
contract LocalFactory {
    function deployPair(address house, uint256 price) external returns (EinPaperProofNFT paper, EinTileBaseV2 tiles) {
        paper = new EinPaperProofNFT{salt: keccak256("local paper")}(house, price);
        tiles = new EinTileBaseV2{salt: keccak256("local tiles")}(house, price);
    }
}

contract DeploymentTest is Test {
    address private constant HOUSE = 0x293a101C65A367263141E0F354f1c6fCD190CEf3;
    uint256 private constant PRICE = 5_000_000_000_000_000;

    function test_BothCreate2DeploymentsOnEmptyChain() public {
        vm.chainId(11155111);
        LocalFactory factory = new LocalFactory();
        (EinPaperProofNFT paper, EinTileBaseV2 tiles) = factory.deployPair(HOUSE, PRICE);
        emit log_named_bytes("Constructor arguments for each collection", abi.encode(HOUSE, PRICE));
        emit log_named_bytes32("EinPaperProofNFT local runtime keccak256", address(paper).codehash);
        emit log_named_bytes32("EinTileBaseV2 local runtime keccak256", address(tiles).codehash);
        _check(paper, address(factory), type(EinPaperProofNFT).creationCode, keccak256("local paper"));
        _check(tiles, address(factory), type(EinTileBaseV2).creationCode, keccak256("local tiles"));
        assertEq(paper.treasury(), HOUSE);
        assertEq(tiles.treasury(), HOUSE);
        assertEq(paper.mintPrice(), PRICE);
        assertEq(tiles.mintPrice(), PRICE);
    }

    function _check(EinCollection nft, address factory, bytes memory creation, bytes32 salt) private view {
        bytes memory init = bytes.concat(creation, abi.encode(HOUSE, PRICE));
        assertLe(init.length, 49_152);
        assertEq(address(nft), vm.computeCreate2Address(salt, keccak256(init), factory));
        assertEq(nft.owner(), HOUSE);
        assertNotEq(nft.owner(), factory);
        assertEq(nft.totalSupply(), 0);
        assertEq(address(nft).balance, 0);
        bytes memory runtime = address(nft).code;
        assertGt(runtime.length, 0);
        assertLe(runtime.length, 24_576);

        // Skip PUSH immediates and unreachable data when examining the deployed bytecode.
        bool reachable = true;
        for (uint256 pc; pc < runtime.length; ++pc) {
            uint8 op = uint8(runtime[pc]);
            if (op >= 0x60 && op <= 0x7f) {
                pc += op - 0x5f;
                continue;
            }
            if (op == 0x5b) reachable = true;
            if (!reachable) continue;
            assert(op != 0xf2 && op != 0xf4 && op != 0xff);
            if (op == 0 || op == 0x56 || op == 0xf3 || op == 0xfd || op == 0xfe) reachable = false;
        }
    }
}
