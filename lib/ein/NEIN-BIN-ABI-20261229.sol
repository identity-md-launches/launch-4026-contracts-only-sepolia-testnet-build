// NEIN — minimal non-custodial bin: ABI for Paper-to-NFT v2 (review of A's SPEC-PAPER-TO-NFT-PIPELINE-V2-20261229)
// Design law: OpenZeppelin ERC-721 + ERC-2981 + ERC-4906 only; built-in keccak256 only (zero custom crypto);
// contracts hold NO funds (mint price forwarded to the House Safe in the same call, receive()/fallback revert);
// every proof payload is supplied at mint by the minter's wallet from the Stage-4 pack (zero server keys).
// ERC-4906 MetadataUpdate carries errata so corrections travel beside the original mint (spec section 2.3).

interface IEinPaperProofNFT {                       // Paper Proof Editions
    struct Proof {                                // one storage slot pack per edition
        bytes32 merkle;                           // paper_merkle_sha256  (tokenId = uint256(keccak256(merkle)))
        bytes32 lean;                             // lean_sha256
        bytes32 imdTx;                            // settled Mainnet audit txHash
        uint32 theorems;                          // theorem count
        uint8  axiomClass;                        // 0 = no nonstandard axioms
    }
    function mint(address to, uint256 tokenId, Proof calldata p, string calldata packURI, string calldata correctionsURI) external payable;
    function proofOf(uint256 tokenId) external view returns (Proof memory);
    function packURI(uint256 tokenId) external view returns (string memory);       // ein://einh1_… + IPFS CID in the pack JSON
    function setCorrectionsURI(uint256 tokenId, string calldata uri) external;      // onlyOwner(Safe) -> MetadataUpdate(tokenId)
    function mintPrice() external view returns (uint256);
    function treasury() external view returns (address);                            // immutable House Safe
    function licence() external pure returns (string memory);                       // "CC BY-NC 4.0; commercial licensing on application"
}

interface IEinTileBaseV2 {                          // L=18 Earth ~1 m^2 tiles, 6-regular CASPr interior
    function mint(address to, uint64 tileId18, uint256 parentId, uint8 mask6) external payable;
    function expand(uint256 tokenId, uint8 slot, uint64 childTile18) external payable;  // legal 6-neighbour only, 5 slots max
    function tile(uint256 tokenId) external view returns (uint64 tileId18, uint256 parentId, uint8 mask6);
    function account(uint256 tokenId) external view returns (address);                  // ERC-6551 TBA via live PSTRegistry/PSTAccount
    function treasury() external view returns (address);
    function licence() external pure returns (string memory);
}

// Invariants to test (Foundry / IMD launch.open):
//  1. tokenId == uint256(keccak256(merkle)) else revert; no duplicate merkle mint.
//  2. msg.value == mintPrice and address(this).balance == 0 after every mint (forwarded to the Safe, exact wei, no dust split on-chain).
//  3. tileId18 < 732_433_546_689_075 (= 205*c14) so L=18 fits uint64 (full 205-globe uint64 ceiling L=22; uint256 ceiling L=87 Pell / L=86 octal; single-patch k=21/85).
//  4. mask6 popcount <= 6; expand reverts on a taken slot, on a non-neighbour, and beyond 5 expansions (bit0 = bundled).
//  5. setCorrectionsURI only from the Safe and emits MetadataUpdate; proof fields are immutable after mint.
//  6. royaltyInfo respects ERC-2981 with the receiver == Safe; consent/governance flags default false and clear on transfer.
