// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {ERC165Checker} from "@openzeppelin/contracts/utils/introspection/ERC165Checker.sol";
import {IEinTileBaseV2} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinCollection} from "./EinCollection.sol";

interface IERC6551Registry {
    function account(address implementation, bytes32 salt, uint256 chainId, address tokenContract, uint256 tokenId)
        external
        view
        returns (address);
}

/// @notice L=18 tiles. Token IDs are tile IDs plus one, leaving parent ID zero for roots.
contract EinTileBaseV2 is EinCollection, IEinTileBaseV2 {
    uint64 public constant MAX_TILES = 732_433_546_689_075;
    address public constant REGISTRY = 0x000000006551c19487814612e58FE06813775758;
    bytes4 private constant ERC6551_ACCOUNT_ID = 0x6faff5f1;
    uint8 private constant BUNDLED = 1;
    uint8 private constant FULL_MASK = 0x3f;

    struct TileState {
        uint64 parentId;
        uint8 mask6;
    }

    struct Neighbourhood {
        uint8 present;
        uint64[6] ids;
    }

    // Only the unminted state has a zero mask. Occupancy and lineage share one slot.
    mapping(uint64 tileId18 => TileState) private _tiles;
    mapping(uint64 tileId18 => Neighbourhood) private _neighbours;
    address private _accountImplementation;

    event NeighboursSet(uint64 indexed tileId18, uint8 present, uint64[] neighbours);
    event Expanded(uint256 indexed tokenId, uint8 indexed slot, uint64 indexed childTile18);
    event AccountImplementationSet(address indexed implementation);

    error TileOutOfRange();
    error TileOccupied();
    error InvalidRoot();
    error InvalidSlot();
    error SlotTaken();
    error InvalidNeighbours();
    error NeighboursAlreadySet();
    error NeighboursNotConfigured();
    error NotNeighbour();
    error AccountNotConfigured();
    error AccountAlreadyConfigured();
    error InvalidImplementation();
    error RegistryUnavailable();

    constructor(address houseSafe, uint256 price) EinCollection("EIN Tile Base v2", "EINTB", houseSafe, price) {}

    /// @dev Only expand can create a parent link or consume a slot.
    function mint(address to, uint64 tileId18, uint256 parentId, uint8 mask6)
        external
        payable
        override
        nonReentrant
        exactPrice
    {
        if (parentId != 0 || mask6 != BUNDLED) revert InvalidRoot();
        _mintTile(to, tileId18, 0);
    }

    function expand(uint256 tokenId, uint8 slot, uint64 childTile18) external payable override nonReentrant exactPrice {
        if (ownerOf(tokenId) != msg.sender) revert NotHolder();
        if (slot == 0 || slot > 5) revert InvalidSlot();
        _checkRange(childTile18);

        uint64 id = SafeCast.toUint64(tokenId - 1);
        TileState storage parent = _tiles[id];
        uint8 bit = uint8(1) << slot;
        if (parent.mask6 & bit != 0) revert SlotTaken();

        Neighbourhood storage row = _neighbours[id];
        if (row.present == 0) revert NeighboursNotConfigured();
        if (row.present & bit == 0 || row.ids[slot] != childTile18) revert NotNeighbour();

        parent.mask6 |= bit;
        emit Expanded(tokenId, slot, childTile18);
        emit MetadataUpdate(tokenId);
        _mintTile(msg.sender, childTile18, id + 1);
    }

    function _mintTile(address to, uint64 id, uint64 parentId) private {
        _checkRange(id);
        if (occupied(id)) revert TileOccupied();
        _tiles[id] = TileState(parentId, BUNDLED);
        _issue(to, uint256(id) + 1);
    }

    function _checkRange(uint64 id) private pure {
        if (id >= MAX_TILES) revert TileOutOfRange();
    }

    function occupied(uint64 tileId18) public view returns (bool) {
        return _tiles[tileId18].mask6 != 0;
    }

    function tile(uint256 tokenId) external view override returns (uint64 tileId18, uint256 parentId, uint8 mask6) {
        _requireOwned(tokenId);
        tileId18 = SafeCast.toUint64(tokenId - 1);
        TileState storage t = _tiles[tileId18];
        return (tileId18, t.parentId, t.mask6);
    }

    /// @notice Publish one permanent CASPr row. Supply one ID per present bit in ascending slot order.
    /// @dev Slot zero identifies the bundled neighbour. Absent boundary edges remain disabled.
    function setNeighbours(uint64 tileId18, uint8 present, uint64[] calldata neighbours) external onlyOwner {
        _checkRange(tileId18);
        if (_neighbours[tileId18].present != 0) revert NeighboursAlreadySet();
        Neighbourhood memory row = _decodeRow(tileId18, present, neighbours);
        if (row.present == 0) revert InvalidNeighbours();
        _neighbours[tileId18] = row;
        emit NeighboursSet(tileId18, present, neighbours);
    }

    /// @dev Mark the row present only after validating all entries, including the bundled neighbour.
    function _decodeRow(uint64 tileId18, uint8 present, uint64[] calldata neighbours)
        private
        pure
        returns (Neighbourhood memory row)
    {
        if (present > FULL_MASK || present & BUNDLED == 0) return row;
        uint256 index = 0;
        for (uint8 slot; slot < 6; ++slot) {
            if (present & (uint8(1) << slot) == 0) continue;
            if (index >= neighbours.length) return row;
            uint64 child = neighbours[index];
            if (child >= MAX_TILES || child == tileId18) return row;
            for (uint256 i; i < index; ++i) {
                if (neighbours[i] == child) return row;
            }
            row.ids[slot] = child;
            ++index;
        }
        if (index == neighbours.length) row.present = present;
    }

    function neighbourhood(uint64 tileId18) external view returns (uint8 present, uint64[6] memory ids) {
        Neighbourhood storage row = _neighbours[tileId18];
        return (row.present, row.ids);
    }

    /// @notice Bind the Sepolia PSTAccount implementation once its deployment has been verified.
    function setAccountImplementation(address implementation) external nonReentrant onlyOwner {
        if (_accountImplementation != address(0)) revert AccountAlreadyConfigured();
        if (
            implementation == address(0) || implementation.code.length == 0
                || !ERC165Checker.supportsInterface(implementation, ERC6551_ACCOUNT_ID)
        ) {
            revert InvalidImplementation();
        }
        _accountImplementation = implementation;
        emit AccountImplementationSet(implementation);
    }

    function accountImplementation() public view returns (address) {
        if (_accountImplementation == address(0)) revert AccountNotConfigured();
        return _accountImplementation;
    }

    /// @notice Predict only. No account is deployed and no calls execute through it.
    function account(uint256 tokenId) external view override returns (address) {
        _requireOwned(tokenId);
        address implementation = accountImplementation();
        if (implementation.code.length == 0) revert InvalidImplementation();
        if (REGISTRY.code.length == 0) revert RegistryUnavailable();
        return IERC6551Registry(REGISTRY).account(implementation, bytes32(0), block.chainid, address(this), tokenId);
    }

    function mintPrice() external view returns (uint256) {
        return _price;
    }

    function treasury() external view override returns (address) {
        return _treasury;
    }

    function licence() external pure override returns (string memory) {
        return LICENCE;
    }
}
