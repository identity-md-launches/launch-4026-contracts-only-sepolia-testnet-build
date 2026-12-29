// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {EinTileBaseV2, IERC6551Registry} from "../src/EinTileBaseV2.sol";
import {Fixtures} from "./Fixtures.sol";

/// @dev Advertises the required interface for prediction tests only.
contract AccountInterfaceFixture {
    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == 0x6faff5f1;
    }
}

contract AccountTest is Fixtures {
    address private implementation = address(new AccountInterfaceFixture());
    address private constant REGISTRY = 0x000000006551c19487814612e58FE06813775758;

    // Canonical ERC-6551 registry runtime from Sepolia block 12,438,769 (matches EIP-6551).
    bytes private constant RUNTIME =
        hex"608060405234801561001057600080fd5b50600436106100365760003560e01c8063246a00211461003b5780638a54c52f1461006a575b600080fd5b61004e6100493660046101b7565b61007d565b6040516001600160a01b03909116815260200160405180910390f35b61004e6100783660046101b7565b6100e1565b600060806024608c376e5af43d82803e903d91602b57fd5bf3606c5285605d52733d60ad80600a3d3981f3363d3d373d3d3d363d7360495260ff60005360b76055206035523060601b60015284601552605560002060601b60601c60005260206000f35b600060806024608c376e5af43d82803e903d91602b57fd5bf3606c5285605d52733d60ad80600a3d3981f3363d3d373d3d3d363d7360495260ff60005360b76055206035523060601b600152846015526055600020803b61018b578560b760556000f580610157576320188a596000526004601cfd5b80606c52508284887f79f19b3655ee38b1ce526556b7731a20c8f218fbda4a3990b6cc4172fdf887226060606ca46020606cf35b8060601b60601c60005260206000f35b80356001600160a01b03811681146101b257600080fd5b919050565b600080600080600060a086880312156101cf57600080fd5b6101d88661019b565b945060208601359350604086013592506101f46060870161019b565b94979396509194608001359291505056fea2646970667358221220ea2fe53af507453c64dd7c1db05549fa47a298dfb825d6d11e1689856135f16764736f6c63430008110033";

    function test_OnlyOwnerCanBindImplementationOnceAndItMustHaveCode() public {
        uint256 id = _root(0);
        vm.expectRevert(EinTileBaseV2.AccountNotConfigured.selector);
        tiles.account(id);
        vm.expectRevert(EinTileBaseV2.AccountNotConfigured.selector);
        tiles.accountImplementation();
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, alice));
        tiles.setAccountImplementation(implementation);
        vm.startPrank(SAFE);
        vm.expectRevert(EinTileBaseV2.InvalidImplementation.selector);
        tiles.setAccountImplementation(address(0));
        vm.expectRevert(EinTileBaseV2.InvalidImplementation.selector);
        tiles.setAccountImplementation(bob);
        vm.expectRevert(EinTileBaseV2.InvalidImplementation.selector);
        tiles.setAccountImplementation(address(paper));

        vm.expectEmit(true, false, false, true, address(tiles));
        emit EinTileBaseV2.AccountImplementationSet(implementation);
        tiles.setAccountImplementation(implementation);
        vm.expectRevert(EinTileBaseV2.AccountAlreadyConfigured.selector);
        tiles.setAccountImplementation(address(paper));
        vm.stopPrank();
        assertEq(tiles.accountImplementation(), implementation);
        vm.expectRevert(EinTileBaseV2.RegistryUnavailable.selector);
        tiles.account(id);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 2));
        tiles.account(2);
    }

    function test_ImplementationCodeMustStillExistAtUse() public {
        uint256 id = _root(5);
        vm.prank(SAFE);
        tiles.setAccountImplementation(implementation);
        vm.etch(implementation, "");
        vm.expectRevert(EinTileBaseV2.InvalidImplementation.selector);
        tiles.account(id);
    }

    // Independent address derivation for the canonical creation prefix, proxy and ABI-encoded footer.
    function _expected(uint256 id) private view returns (address) {
        bytes32 salt = bytes32(0);
        bytes32 initHash = keccak256(
            abi.encodePacked(
                hex"3d60ad80600a3d3981f3",
                hex"363d3d373d3d3d363d73",
                implementation,
                hex"5af43d82803e903d91602b57fd5bf3",
                abi.encode(salt, vm.getChainId(), address(tiles), id)
            )
        );
        return vm.computeCreate2Address(salt, initHash, REGISTRY);
    }

    function testFuzz_CanonicalPredictionUsesExactTupleAndSurvivesTransfer(uint64 raw) public {
        assertEq(tiles.REGISTRY(), REGISTRY);
        vm.etch(REGISTRY, RUNTIME);
        assertEq(REGISTRY.codehash, 0xda1d5b06e579f9e42e59b00fbc22939896ecb38dc8830d40de0a2508fecd6735);
        uint256 id = _root(raw % CAP);
        vm.prank(SAFE);
        tiles.setAccountImplementation(implementation);
        vm.expectCall(
            REGISTRY,
            abi.encodeCall(
                IERC6551Registry.account, (implementation, bytes32(0), uint256(11155111), address(tiles), id)
            )
        );
        address result = tiles.account(id);
        assertEq(result, _expected(id));
        assertEq(result.code.length, 0);
        vm.prank(alice);
        tiles.transferFrom(alice, bob, id);
        assertEq(tiles.account(id), result);
        vm.chainId(1);
        assertNotEq(tiles.account(id), result);
        assertEq(tiles.account(id), _expected(id));
    }
}
