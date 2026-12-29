// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IEinPaperProofNFT} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinCollection} from "./EinCollection.sol";

/// @notice An immutable commitment to the minter's Stage-4 paper pack, with separate owner-maintained errata.
contract EinPaperProofNFT is EinCollection, IEinPaperProofNFT {
    mapping(uint256 tokenId => Proof) private _proofs;
    mapping(uint256 tokenId => string) private _packs;
    mapping(uint256 tokenId => string) private _corrections;

    error WrongTokenId();
    error PaperAlreadyMinted();

    constructor(address houseSafe, uint256 price) EinCollection("EIN Paper Proof", "EINP", houseSafe, price) {}

    function mint(address to, uint256 tokenId, Proof calldata p, string calldata pack, string calldata corrections)
        external
        payable
        override
        nonReentrant
        exactPrice
    {
        if (tokenId != uint256(keccak256(abi.encodePacked(p.merkle)))) revert WrongTokenId();
        // One deterministic key per root, no burn path and no other way to write a proof.
        if (_ownerOf(tokenId) != address(0)) revert PaperAlreadyMinted();
        _proofs[tokenId] = p;
        _packs[tokenId] = pack;
        _corrections[tokenId] = corrections;
        _issue(to, tokenId);
    }

    function proofOf(uint256 tokenId) external view override returns (Proof memory) {
        _requireOwned(tokenId);
        return _proofs[tokenId];
    }

    function packURI(uint256 tokenId) public view override returns (string memory) {
        _requireOwned(tokenId);
        return _packs[tokenId];
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        return packURI(tokenId);
    }

    function correctionsURI(uint256 tokenId) external view returns (string memory) {
        _requireOwned(tokenId);
        return _corrections[tokenId];
    }

    function setCorrectionsURI(uint256 tokenId, string calldata uri) external override onlyOwner {
        _requireOwned(tokenId);
        _corrections[tokenId] = uri;
        emit MetadataUpdate(tokenId);
    }

    function mintPrice() external view override returns (uint256) {
        return _price;
    }

    function treasury() external view override returns (address) {
        return _treasury;
    }

    function licence() external pure override returns (string memory) {
        return LICENCE;
    }
}
