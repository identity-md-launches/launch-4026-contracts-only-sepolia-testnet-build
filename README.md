# EIN Paper-to-NFT v2 · Sepolia

This Foundry project builds two application contracts for Ethereum Sepolia (chain ID `11155111`). Both start with zero supply. Deployment is pending the separate IdentityMD launch. The [factory rehearsal](docs/forge-deployment.log) records local results only. There are no live addresses, transaction receipts or explorer verifications for these applications in this build.

**The House address is a single-key account, not a Safe multisig.** The brief names `0x293a101C65A367263141E0F354f1c6fCD190CEf3` as the House Safe and fixes it as owner and treasury, so both contracts use it as given. Read on 2026-12-30 at [Sepolia block 12,439,707](https://sepolia.etherscan.io/block/12439707): the [address](https://sepolia.etherscan.io/address/0x293a101C65A367263141E0F354f1c6fCD190CEf3) has no code and nonce 1, so it is an externally owned account that has already signed there. At [Mainnet block 26,739,466](https://etherscan.io/block/26739466) its code is the 23-byte EIP-7702 delegation `0xef01005a7fc11397e9a8ad41bf10bf13f22b0a63f96f6d` and its nonce is 6. No Safe can be created at an address whose key has signed. The consequences are the requester's to accept before paid use:

- Every owner power (`verifyPaper`, `setCorrectionsURI`, `setNeighbours`, the one-time `setAccountImplementation`, ownership handover and renounce) and all proceeds and royalties rest on one key, not on a threshold of signers.
- Ownership can move to a real Safe through Ownable2Step. The treasury and royalty receiver are immutable and cannot move.
- A plain payment to a codeless account succeeds, so issuance works today. Every mint and expansion pushes the price to the treasury and reverts with `TreasuryPaymentFailed` when that fails. If the key installs an EIP-7702 delegation on Sepolia whose code rejects plain ETH, all issuance stops until the delegation is removed. Nothing is lost while it is stopped.

## Build and verification

Run from the repository root with Foundry and solc 0.8.26 available locally.

```sh
export FOUNDRY_FUZZ_SEED=0xab84caa5218461f81efb7be0530889b95bf5559a418b219bd3c263c72add87ff
forge fmt --check
forge build
forge test
forge test --match-test '^testFuzz_' --fuzz-runs 10000
forge test --match-contract DeploymentTest -vv
```

[foundry.toml](foundry.toml) pins Solidity 0.8.26, Cancun, optimizer 200 runs and `bytecode_hash = "none"`. No network, RPC, environment lookups in tests, submodules, FFI or external compiler paths are needed. The seed above reproduces the requested campaign.

| Evidence | What it covers |
| --- | --- |
| [Offline build](docs/forge-build.log) | Compiler, runtime and creation sizes |
| [Foundry suite](docs/forge-test.log) | 54 passing results across ten suites: 53 unit and fuzz tests, including eleven 512-case fuzz tests, and a grouped campaign of three invariants |
| [Extended fuzzing](docs/forge-fuzz-10000.log) | 10,000 cases for each of the eleven fuzz tests |
| [Local deployment](docs/forge-deployment.log) | Constructor encoding and runtime hashes for comparison at launch |

The [stateful handler](test/invariant/SequenceHandler.sol) maintains its own record of paper commitments, errata, owners, tile occupancy, masks, parents and expected receipts. An intentionally small synthetic graph includes both extreme valid IDs and competing parents. Each sequence starts with live objects. Every new paper is first attempted without verification, then verified by the House, then attempted with a forged proof, recipient, pack and errata, and only then minted, and the model checks each edition against the commitment the House recorded. Eight actions mix issuance, corrections, failed calls, transfers and expansions. Expected rejections check revert data. Unexpected handler reverts fail the campaign. Foundry ran 128 sequences of 64 actions, with 8,192 calls and zero handler reverts.

The supplied interface has no compiler pragma. The interface and all 25 imported OpenZeppelin files are byte-identical to their upstream sources (see [Pinned inputs](#pinned-inputs-and-libraries)). `[fmt] ignore = ["lib/**/*"]` in [foundry.toml](foundry.toml) keeps `forge fmt` away from them however it is invoked. Solc therefore reports the interface's missing pragma on every build. Forge also flags the event after the ERC-165 query in `setAccountImplementation`. The OpenZeppelin checker uses read-only `STATICCALL` for that query, the setter is guarded and the event follows successful validation and storage. These are local tests and build checks. Independent review, Slither, live account integration and explorer verification remain separate.

## Deployment parameters

Both constructors are nonpayable and accept exactly `(address houseSafe, uint256 price)`. Use the following arguments in order, sending zero ETH at creation.

| Solidity contract | Collection | Initial owner and immutable treasury | Price in wei |
| --- | --- | --- | ---: |
| [EinPaperProofNFT](src/EinPaperProofNFT.sol) | EIN Paper Proof · EINP | `0x293a101C65A367263141E0F354f1c6fCD190CEf3` | `5000000000000000` |
| [EinTileBaseV2](src/EinTileBaseV2.sol) | EIN Tile Base v2 · EINTB | `0x293a101C65A367263141E0F354f1c6fCD190CEf3` | `5000000000000000` |

The single address assigns both roles so the factory cannot accidentally retain ownership. The launch uses the brief's example of 0.005 ETH for each new NFT, including a child created by expansion. Each price is independently fixed at construction. The pair requires no constructor calls to external services. [DeploymentTest](test/Deployment.t.sol) exercises both CREATE2 deployments in one local factory call, compares predicted addresses and checks bytecode bounds and prohibited opcodes.

The launch service supplies the manifest, factory, salts, attestation and broadcast after review. At launch, retain the successful Sepolia transaction hash, receipt, block hash and factory events identifying both addresses. Compare each address's runtime keccak256 with the [local hashes](docs/forge-deployment.log) for the arguments above. Verify the source and constructor arguments independently on the explorer. At the deployment block check `owner()`, `treasury()`, `mintPrice()`, `totalSupply()`, ETH balances, names, symbols, and `royaltyInfo(1, 10000)` returning the House and 200. Record both explorer verification links with the receipts.

## After launch

The owner holds one standing responsibility on `EinPaperProofNFT` and two configuration responsibilities on `EinTileBaseV2`. The launch supplied no list of verified papers, no authoritative L=18 adjacency table and no Sepolia PSTAccount implementation. Root tile issuance and ERC-721 transfers work independently of these settings. Paper issuance and expansion do not.

1. **Paper verification (standing, once per paper).** No paper can be minted until the owner has verified it. For each paper, check the Stage-4 pack off chain (Merkle root, Lean SHA-256, settled Mainnet audit transaction, theorem count, axiom class, pack URI, initial corrections URI and the author's receiving address). Read `paperCommitment(to, proof, packURI, correctionsURI)` from the contract (a pure call, equal to `keccak256(abi.encode(to, proof, packURI, correctionsURI))`) and send `verifyPaper(bytes32 merkle, bytes32 commitment)`. Check `PaperVerified` and `verifiedCommitment(merkle)` afterwards. Until the edition is minted the owner can replace a mistaken commitment or withdraw it by writing zero. After the mint every call reverts with `PaperAlreadyMinted` and the record is final. Unverified roots revert with `PaperNotVerified`. Any other recipient, proof field, pack or initial errata reverts with `PaperMismatch`.

2. **Token-bound accounts (once).** Obtain the verified Sepolia deployment of the Mainnet-compatible PSTAccount implementation from the PST maintainers. Check its source, runtime and control semantics. Call `setAccountImplementation(address)` once. The contract checks code and ERC-165 support for `IERC6551Account` (`0x6faff5f1`) and emits `AccountImplementationSet`. Interface support alone cannot establish provenance. Until set, `accountImplementation()` and `account(id)` for existing tokens revert with `AccountNotConfigured`. The immutable binding is enforced by a write-once storage slot so no placeholder address is needed.
3. **CASPr adjacency (once per source tile, permanent).** Obtain the authoritative ordered neighbour IDs, bundled direction and boundary availability from the EIN L=18 mapping maintainer for each source tile to be expanded. Publish each row once with `setNeighbours(uint64 tileId18, uint8 present, uint64[] neighbours)`. Review the row before signing and verify `NeighboursSet` and `neighbourhood(tileId18)` afterwards. Rows can be published on demand before or after a root mint. Missing rows revert with `NeighboursNotConfigured`. The [pinned ABI](lib/ein/NEIN-BIN-ABI-20261229.sol) specifies a neighbour check and a capacity, but supplies no coordinate-to-slot predicate. The contract enforces the published table exactly. Correct geography, slot numbering, cross-patch consistency and timely publication depend on the House.

For an interior row, `present = 63` and the six IDs follow slots 0 through 5. For a boundary row, omit absent edges and clear their bits. For example, `present = 37` encodes slots 0, 2 and 5 in that order. Bit 0 must be present. All IDs must be different, in range and different from the source. A valid tile ID of zero is distinguishable from an unavailable edge through the presence mask. Bundling reserves slot 0 without separately issuing or occupying its neighbour. Each expansion tests an exact directed edge. No numerical distance assumption is made.

### Account lookup

For an existing tile, `account(tokenId)` queries the [canonical ERC-6551 registry](https://eips.ethereum.org/EIPS/eip-6551) at `0x000000006551c19487814612e58FE06813775758` with the bound implementation, zero salt, current chain ID, tile collection and token ID. Zero salt selects one deterministic account per token for this implementation. The call predicts an address. It creates no account and confers no custody on the collection. Verify any account implementation and control path before funding a predicted address.

At block `12438769` (hash `0x95115978977ddb1c909564c27c52f83353e1dd9772fc4b478f484b11bd7cd568`), the registry runtime had keccak256 `0xda1d5b06e579f9e42e59b00fbc22939896ecb38dc8830d40de0a2508fecd6735`. [AccountTest](test/Account.t.sol) uses that runtime offline and compares predictions against an independent CREATE2 calculation. Its implementation fixture only advertises interfaces.

## Issuance and administration

- **Paper.** A root can be minted only with the record the owner verified for it. The minter's wallet still supplies the whole Stage-4 payload at mint, as the pinned ABI specifies. The contract holds only a 32-byte commitment beforehand and no signing key is involved. Hash the raw 32-byte paper Merkle root with `uint256(keccak256(abi.encodePacked(p.merkle)))`. The contract requires that exact token ID, rejects an existing ID, and requires recipient, proof tuple, pack URI and initial corrections URI to match the verified commitment. There is no burn or replacement path. `proofOf`, `packURI` and `tokenURI` stay tied to the original mint. The current collection owner alone can call `setCorrectionsURI` on an existing token, and the initial corrections URI is the one the owner verified. Readers should refresh `correctionsURI` on ERC-4906 `MetadataUpdate`.
- **Verification boundary.** Roots are public before their mint. An earlier build let the first caller for a root fix its proof fields, URIs and holder for ever. Now the payer is the only free variable: anyone may pay for a verified edition, including by copying a pending mint, and the result is the same token with the same record delivered to the same recipient. The author's own later transaction then reverts and returns its payment. The contract cannot judge a paper. Whether a pack is genuine, and whose it is, is decided by the owner off chain, and the owner can change that decision for a root until its edition exists. The pinned ABI carries no witness, so this owner step is this build's reading of 'one token per unique verified paper Merkle root'. Tiles remain open: see Expansion.
- **Tiles.** Valid IDs are `0 <= tileId18 < 732433546689075`. The NFT ID is `tileId18 + 1` to reserve parent token ID zero for roots. Use `mint(to, tileId18, 0, 1)`. Other initial parents or masks would allow fabricated links or pre-consumed slots and are rejected. The nonzero mask is also the occupancy record. `tile(tokenId)` returns the location, parent token ID and actual used mask. Tile metadata lives in this getter. No base URI was supplied.
- **Expansion.** Only the current parent holder can call `expand(tokenId, slot, childTile18)`. Slots 1–5 must be present and unused, and the configured destination must still be free. Success sets the parent bit, emits `Expanded` and `MetadataUpdate`, and safely mints a separately transferable child to the caller with the parent token ID and mask 1. Children may themselves expand. Occupancy is global and permanent across transfers. Three consequences follow from the brief's rules and are covered in [TileTrustTest](test/TileTrust.t.sol). Root issuance is open, so anyone can root-mint a tile that a published row names as a neighbour, including the bundled slot-0 neighbour, which the base mint does not occupy. That slot of the parent then reverts with `TileOccupied` for ever, at no cost to the holder beyond the lost option. The neighbour table constrains lineage only, never who may hold a tile. The child is safely minted to the caller, so a contract holding a parent needs `onERC721Received` to expand. Reserving neighbours for a parent's holder would be a different design and is the requester's decision.
- **Payments.** Each payable entry point checks the exact price and uses OpenZeppelin ReentrancyGuard. A failing NFT receiver or treasury rolls back the full operation. Direct ETH and unknown calls revert. [Forced ETH credits](https://eips.ethereum.org/EIPS/eip-6780) can occur outside a contract call. The next successful issuance forwards any such surplus together with the price and checks for zero balance after the treasury callback. There is no sweep, withdrawal or payment queue.
- **Royalties and licence.** OpenZeppelin ERC-2981 uses the reduced fraction 1/50 for 200 basis points, rounded down, without overflowing even at the largest sale price. Marketplace payment is voluntary. Both `licence()` functions return exactly `CC BY-NC 4.0; commercial licensing on application`.
- **Control.** Each collection uses Ownable2Step. A successor must accept before gaining owner powers. An ownership change leaves proceeds and royalties fixed. Renouncing ownership permanently disables future owner actions: no further paper can be verified (already verified roots stay mintable), no corrections can be published, and no new adjacency row can be added, while root tile mints continue. `renounceOwnership` is left as OpenZeppelin provides it. Treat it as closing both collections to new verified content. Holder-only `setFlags` records optional consent and governance preferences, initially false. Both clear on every transfer and grant no powers over the collection. There is no upgrade path, admin mint bypass, protocol ERC-20, pool or distributor.

## Pinned inputs and libraries

| Source | Vendored content | SHA-256 of upstream file or archive |
| --- | --- | --- |
| [NEIN ABI](https://pds.ein.place/drop/launch-20261223/formal-publishing/pst-hyper-nft-canon/contracts/NEIN-BIN-ABI-20261229.sol) | Interface file under `lib/ein`, byte-identical (3,411 bytes) | `ff2ef31b2572e5fa8efafea6d9b4b6eae54372312ebf1bd596b9f9d1e648835f` |
| [OpenZeppelin Contracts 5.5.0](https://registry.npmjs.org/@openzeppelin/contracts/-/contracts-5.5.0.tgz) | 25 imported Solidity sources, each byte-identical to the same path in the archive, and the [MIT licence](lib/openzeppelin-contracts/LICENSE) | `7a5671f9819758add3f092d56edd46471b2d8e87c6f226aa5a2ec82edb35f189` |
| [forge-std 1.12.0](https://codeload.github.com/foundry-rs/forge-std/tar.gz/refs/tags/v1.12.0) | Test library sources and [MIT](lib/forge-std/LICENSE-MIT) / [Apache](lib/forge-std/LICENSE-APACHE) licences | `dbb032f958ad2b0e34b16dea1d7f827a4f9a6ce795070f7b3e9eae850032edb2` |

Check the pins with `sha256sum lib/ein/NEIN-BIN-ABI-20261229.sol` and by comparing each file under `lib/openzeppelin-contracts/contracts` with `package/<same path>` from the archive. Do not run a formatter over `lib/`.
