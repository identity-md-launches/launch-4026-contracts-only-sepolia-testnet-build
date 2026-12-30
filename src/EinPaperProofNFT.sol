// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IEinPaperProofNFT} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinCollection} from "./EinCollection.sol";

/// @notice An immutable commitment to the minter's Stage-4 paper pack, with separate owner-maintained errata.
/// @dev A root is mintable only with the exact record the owner verified for it, so the one edition of a
/// public root cannot be taken, or its permanent record chosen, by whichever caller arrives first.
contract EinPaperProofNFT is EinCollection, IEinPaperProofNFT {
    mapping(bytes32 merkle => bytes32) private _verified;
    mapping(uint256 tokenId => Proof) private _proofs;
    mapping(uint256 tokenId => string) private _packs;
    mapping(uint256 tokenId => string) private _corrections;

    event PaperVerified(bytes32 indexed merkle, bytes32 commitment);

    error WrongTokenId();
    error PaperAlreadyMinted();
    error PaperNotVerified();
    error PaperMismatch();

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
        // The payer is free; recipient, proof, pack and initial errata are exactly what the owner verified.
        bytes32 verified = _verified[p.merkle];
        if (verified == bytes32(0)) revert PaperNotVerified();
        if (verified != paperCommitment(to, p, pack, corrections)) revert PaperMismatch();
        _proofs[tokenId] = p;
        _packs[tokenId] = pack;
        _corrections[tokenId] = corrections;
        _issue(to, tokenId);
    }

    /// @notice Record, replace or (with zero) withdraw the verified record of a root that has no edition yet.
    /// @dev Pass `paperCommitment(to, p, pack, corrections)`. Nothing can change once the edition exists.
    function verifyPaper(bytes32 merkle, bytes32 commitment) external onlyOwner {
        if (_ownerOf(uint256(keccak256(abi.encodePacked(merkle)))) != address(0)) revert PaperAlreadyMinted();
        _verified[merkle] = commitment;
        emit PaperVerified(merkle, commitment);
    }

    /// @notice The digest `mint` compares: recipient, full proof tuple, pack URI and initial corrections URI.
    function paperCommitment(address to, Proof calldata p, string calldata pack, string calldata corrections)
        public
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(to, p, pack, corrections));
    }

    /// @notice The commitment recorded for a root. Zero means the root is not mintable.
    function verifiedCommitment(bytes32 merkle) external view returns (bytes32) {
        return _verified[merkle];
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
