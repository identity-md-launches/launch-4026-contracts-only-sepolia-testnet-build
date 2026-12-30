// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {IEinPaperProofNFT, IEinTileBaseV2} from "ein/NEIN-BIN-ABI-20261229.sol";
import {EinCollection} from "../../src/EinCollection.sol";
import {EinPaperProofNFT} from "../../src/EinPaperProofNFT.sol";
import {EinTileBaseV2} from "../../src/EinTileBaseV2.sol";

/// @dev A token receiver, or the treasury once etched there, that re-enters its caller during every issuance.
contract Hostile is IERC721Receiver {
    bool public refuses;
    uint256 public attempts;
    uint256 public breaches;

    function setRefuses(bool refuses_) external {
        refuses = refuses_;
    }

    function _reenter() private {
        ++attempts;
        uint256 price = 0.005 ether;
        IEinPaperProofNFT.Proof memory p;
        // The handler has the owner verify these roots for 0xBEEF, so only the guard stands in the way.
        p.merkle = bytes32(1 + attempts % 32);
        uint256 id = uint256(keccak256(abi.encode(p.merkle)));
        // Whichever collection is calling, one of these is a complete and payable mint in it.
        (bool a,) =
            msg.sender.call{value: price}(abi.encodeCall(IEinPaperProofNFT.mint, (address(0xBEEF), id, p, "", "")));
        (bool b,) = msg.sender.call{value: price}(
            abi.encodeCall(IEinTileBaseV2.mint, (address(0xBEEF), uint64(5000 + attempts), 0, 1))
        );
        if (a || b) ++breaches;
    }

    receive() external payable {
        if (refuses) revert();
        _reenter();
    }

    function onERC721Received(address, address from, uint256, bytes calldata) external returns (bytes4) {
        if (refuses) return bytes4(0);
        // Only issuance is guarded. A paid mint from the hook of a plain transfer is an ordinary mint.
        if (from == address(0)) _reenter();
        return IERC721Receiver.onERC721Received.selector;
    }
}

/// @dev Inputs are not sorted into valid and invalid beforehand. Each call is made as drawn, and must succeed
///      exactly when the specification's conditions, evaluated on this contract's own records, all hold.
contract AdversarialHandler is Test {
    uint64 public constant CAP = 732_433_546_689_075;
    uint256 public constant PRICE = 0.005 ether;
    uint256 private constant PLACES = 20;
    uint256 private constant ROOTS = 12;

    EinPaperProofNFT private immutable paper;
    EinTileBaseV2 private immutable tiles;
    Hostile private immutable house;
    Hostile private immutable hostile;
    address[4] private actors;

    // Money, from the payers' side.
    uint256 public spent;
    uint256 public credited;
    mapping(address collection => uint256) public pendingCredit;

    struct Record {
        address to;
        bytes32 lean;
        uint32 theorems;
        uint8 axioms;
    }

    string private constant ERRATA = "first errata";
    mapping(bytes32 merkle => bytes32) private commitment;
    mapping(bytes32 merkle => Record) private record;

    uint256[] private papers;
    mapping(uint256 id => address) private paperHolder;
    mapping(uint256 id => address) private mintedTo;
    mapping(uint256 id => bytes32) private proofDigest;
    mapping(uint256 id => bytes32) private errataDigest;

    struct Place {
        address holder;
        uint64 parent;
        uint8 mask;
    }

    uint64[] private minted;
    mapping(uint64 tile => Place) private places;
    mapping(uint64 tile => bytes32) private rowDigest;
    mapping(address collection => mapping(uint256 id => uint8)) private flagBits;
    mapping(address collection => address) private owners;
    mapping(address collection => address) private pending;

    mapping(bytes32 action => uint256) public succeeded;
    mapping(bytes32 action => uint256) public failed;

    constructor(EinPaperProofNFT paper_, EinTileBaseV2 tiles_, address house_) {
        (paper, tiles) = (paper_, tiles_);
        vm.etch(house_, type(Hostile).runtimeCode);
        house = Hostile(payable(house_));
        hostile = new Hostile();
        actors = [makeAddr("payer one"), makeAddr("payer two"), address(hostile), address(new Hostile())];
        Hostile(payable(actors[3])).setRefuses(true);
        for (uint256 i; i < 4; ++i) {
            vm.deal(actors[i], 1_000_000 ether);
        }
        owners[address(paper)] = owners[address(tiles)] = house_;
        for (uint256 k = 1; k <= 32; ++k) {
            IEinPaperProofNFT.Proof memory p;
            p.merkle = bytes32(k);
            vm.prank(house_);
            paper.verifyPaper(p.merkle, keccak256(abi.encode(address(0xBEEF), p, "", "")));
        }
    }

    // ---- helpers ----

    function _place(uint256 i) private pure returns (uint64) {
        i %= PLACES;
        return i < PLACES / 2 ? uint64(i) : CAP - uint64(PLACES - i);
    }

    function _index(uint64 place) private pure returns (uint256) {
        return place < PLACES ? place : PLACES - (CAP - place);
    }

    /// @dev Fuzzed words are often small, which would make every choice read from their high bits the same.
    function _mix(uint256 seed) private pure returns (uint256) {
        return uint256(keccak256(abi.encode(seed)));
    }

    /// @dev Mostly the right price, or the draw would seldom get past it.
    function _value(uint256 seed) private pure returns (uint256) {
        return seed % 8 == 0 ? (seed >> 8) % (2 * PRICE + 1) : PRICE;
    }

    /// @dev One draw in ten names the receiver that refuses tokens.
    function _pick(uint256 seed) private view returns (address) {
        return seed % 10 == 9 ? actors[3] : actors[seed % 3];
    }

    function _accepts(address to) private view returns (bool) {
        return to != address(0) && to != actors[3];
    }

    function _pay(EinCollection nft, address payer, uint256 value, bytes memory data) private returns (bool ok) {
        uint256 before = payer.balance;
        vm.prank(payer);
        (ok,) = address(nft).call{value: value}(data);
        assertEq(before - payer.balance, ok ? PRICE : 0, "payer charged other than the price");
        assertEq(address(nft).balance, ok ? 0 : pendingCredit[address(nft)], "balance held after issuance");
        if (ok) {
            spent += PRICE;
            pendingCredit[address(nft)] = 0;
        }
    }

    function _outcome(bytes32 action, bool ok, bool expected) private {
        assertEq(ok, expected, string.concat(string(abi.encodePacked(action)), ": outcome differs from the rules"));
        if (ok) ++succeeded[action];
        else ++failed[action];
    }

    // ---- actions ----

    function _merkle(uint256 rootSeed) private pure returns (bytes32) {
        return keccak256(abi.encode("root", rootSeed % ROOTS));
    }

    /// @dev The record as the spec defines it: recipient, the whole proof tuple, pack URI and first errata.
    function _commit(address to, IEinPaperProofNFT.Proof memory p) private pure returns (bytes32) {
        return keccak256(abi.encode(to, p, vm.toString(p.lean), ERRATA));
    }

    /// @dev The owner records, replaces or withdraws a root's record; anyone else, or any write after mint, fails.
    function verifyPaper(uint256 rootSeed, uint256 who, bytes32 lean, uint32 theorems, uint8 axioms, bool byOwner)
        external
    {
        who = _mix(who);
        IEinPaperProofNFT.Proof memory p = IEinPaperProofNFT.Proof(_merkle(rootSeed), lean, ~lean, theorems, axioms);
        address to = _pick(who >> 8);
        bytes32 c = who % 8 == 0 ? bytes32(0) : _commit(to, p);
        address owner = owners[address(paper)];
        address caller = byOwner ? owner : _pick(who >> 16);
        bool issued = paperHolder[uint256(keccak256(abi.encode(p.merkle)))] != address(0);
        vm.recordLogs();
        vm.prank(caller);
        (bool ok,) = address(paper).call(abi.encodeCall(EinPaperProofNFT.verifyPaper, (p.merkle, c)));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        _outcome("verifyPaper", ok, caller == owner && !issued);
        assertEq(logs.length, ok ? 1 : 0);
        if (!ok) return;
        assertEq(logs[0].topics[0], EinPaperProofNFT.PaperVerified.selector);
        assertEq(logs[0].topics[1], p.merkle);
        assertEq(logs[0].data, abi.encode(c));
        commitment[p.merkle] = c;
        record[p.merkle] = Record(to, lean, theorems, axioms);
    }

    function mintPaper(uint256 who, uint256 rootSeed, bytes32 lean, uint32 theorems, uint8 axioms, uint256 seed)
        external
    {
        (who, seed) = (_mix(who), _mix(seed));
        bytes32 merkle = _merkle(rootSeed);
        address to = _pick(who >> 8);
        // Mostly the record the owner verified, as an honest minter submits it; otherwise exactly as drawn.
        if (commitment[merkle] != 0 && (seed >> 96) % 4 != 0) {
            Record memory r = record[merkle];
            (to, lean, theorems, axioms) = (r.to, r.lean, r.theorems, r.axioms);
            // One field in four of those is then changed by one bit.
            uint256 tamper = (seed >> 104) % 16;
            if (tamper == 1) theorems ^= 1;
            if (tamper == 2) axioms ^= 1;
            if (tamper == 3) to = to == actors[0] ? actors[1] : actors[0];
            if (tamper == 4) lean ^= bytes32(uint256(1));
        }
        IEinPaperProofNFT.Proof memory p = IEinPaperProofNFT.Proof(merkle, lean, ~lean, theorems, axioms);
        uint256 id = uint256(keccak256(abi.encode(p.merkle)));
        bool wrongId = (seed >> 128) % 8 == 0;
        if (wrongId) id ^= 1 << (seed >> 248);
        bool matches = commitment[merkle] != 0 && commitment[merkle] == _commit(to, p);
        _mintPaper(actors[who % 4], to, id, p, _value(seed), !wrongId && matches);
    }

    function _mintPaper(
        address payer,
        address to,
        uint256 id,
        IEinPaperProofNFT.Proof memory p,
        uint256 value,
        bool verified
    ) private {
        string memory uri = vm.toString(p.lean);
        bool expected = verified && paperHolder[id] == address(0) && value == PRICE && _accepts(to) && !house.refuses();
        bytes memory data = abi.encodeCall(IEinPaperProofNFT.mint, (to, id, p, uri, ERRATA));
        bool ok = _pay(paper, payer, value, data);
        _outcome("mintPaper", ok, expected);
        if (!ok) return;
        papers.push(id);
        paperHolder[id] = mintedTo[id] = to;
        proofDigest[id] = keccak256(abi.encode(p, uri));
        errataDigest[id] = keccak256(bytes(ERRATA));
    }

    function mintTile(uint256 who, uint256 placeSeed, uint256 seed) external {
        (who, seed) = (_mix(who), _mix(seed));
        address to = _pick(who >> 8);
        uint64 place = (seed >> 64) % 16 == 0 ? CAP + uint64(placeSeed % 1000) : _place(placeSeed);
        uint256 parentId = (seed >> 72) % 16 == 0 ? minted.length : 0;
        uint8 mask = (seed >> 80) % 16 == 0 ? uint8(placeSeed) : 1;
        uint256 value = _value(seed);
        bool expected = place < CAP && places[place].holder == address(0) && parentId == 0 && mask == 1
            && value == PRICE && _accepts(to) && !house.refuses();
        bool ok = _pay(tiles, actors[who % 4], value, abi.encodeCall(IEinTileBaseV2.mint, (to, place, parentId, mask)));
        _outcome("mintTile", ok, expected);
        if (!ok) return;
        minted.push(place);
        places[place] = Place(to, 0, 1);
    }

    function expand(uint256 who, uint256 placeSeed, uint256 slotSeed, uint256 seed) external {
        (who, seed) = (_mix(who), _mix(seed));
        if (minted.length == 0) return;
        uint64 parent = minted[placeSeed % minted.length];
        // Usually the holder, usually a legal slot, usually its real neighbour.
        address caller = who % 6 == 0 ? _pick(who >> 8) : places[parent].holder;
        uint8 slot = (seed >> 64) % 10 == 0 ? uint8(slotSeed) : uint8(1 + slotSeed % 5);
        (uint8 present, uint64[6] memory ids) = tiles.neighbourhood(parent);
        uint64 child = slot < 6 && (seed >> 72) % 8 != 0 ? ids[slot] : _place(seed >> 80);
        uint256 value = _value(seed);
        bool expected =
            _legal(parent, caller, slot, child, present, ids) && value == PRICE && _accepts(caller) && !house.refuses();
        bool ok = _pay(tiles, caller, value, abi.encodeCall(IEinTileBaseV2.expand, (uint256(parent) + 1, slot, child)));
        _outcome("expand", ok, expected);
        if (!ok) return;
        places[parent].mask += uint8(2 ** slot);
        places[child] = Place(caller, parent + 1, 1);
        minted.push(child);
    }

    function _legal(uint64 parent, address caller, uint8 slot, uint64 child, uint8 present, uint64[6] memory ids)
        private
        view
        returns (bool)
    {
        if (places[parent].holder != caller || slot == 0 || slot > 5) return false;
        if ((places[parent].mask / 2 ** slot) % 2 == 1 || (present / 2 ** slot) % 2 == 0) return false;
        return ids[slot] == child && places[child].holder == address(0);
    }

    /// @dev Rows of every boundary shape, some of them malformed, by the owner or by somebody else.
    function publishRow(uint256 placeSeed, uint256 seed, bool byOwner) external {
        seed = _mix(seed);
        uint64 place = _place(placeSeed);
        uint8 present = uint8(seed % 80);
        if ((seed >> 8) % 8 != 0) present |= 1;
        if ((seed >> 40) % 3 != 0) present = 63;
        uint256 length;
        for (uint256 s; s < 8; ++s) {
            length += (present >> s) & 1;
        }
        bool short = length != 0 && (seed >> 16) % 8 == 0;
        uint64[] memory row = new uint64[](short ? length - 1 : length);
        for (uint256 i; i < row.length; ++i) {
            // Nineteen other places exist, so up to seven consecutive ones are distinct and never the source.
            row[i] = _place(_index(place) + 1 + (i + (seed >> 24)) % (PLACES - 1));
        }
        bool repeats = row.length > 1 && (seed >> 32) % 8 == 0;
        if (repeats) row[row.length - 1] = row[0];

        address owner = owners[address(tiles)];
        address caller = byOwner ? owner : actors[0];
        bool expected =
            caller == owner && rowDigest[place] == 0 && present < 64 && present % 2 == 1 && !short && !repeats;
        vm.prank(caller);
        (bool ok,) = address(tiles).call(abi.encodeCall(EinTileBaseV2.setNeighbours, (place, present, row)));
        _outcome("publishRow", ok, expected);
        if (ok) rowDigest[place] = _rowDigest(place);
    }

    function _rowDigest(uint64 place) private view returns (bytes32) {
        (uint8 present, uint64[6] memory ids) = tiles.neighbourhood(place);
        return present == 0 ? bytes32(0) : keccak256(abi.encode(present, ids));
    }

    function correct(uint256 idSeed, uint256 who, bytes32 text) external {
        who = _mix(who);
        if (papers.length == 0) return;
        uint256 id = papers[idSeed % papers.length];
        address owner = owners[address(paper)];
        address caller = who % 3 == 0 ? _pick(who >> 8) : owner;
        string memory uri = vm.toString(text);
        vm.recordLogs();
        vm.prank(caller);
        (bool ok,) = address(paper).call(abi.encodeCall(IEinPaperProofNFT.setCorrectionsURI, (id, uri)));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        _outcome("correct", ok, caller == owner);
        assertEq(logs.length, ok ? 1 : 0);
        if (!ok) return;
        assertEq(logs[0].emitter, address(paper));
        assertEq(logs[0].topics[0], keccak256("MetadataUpdate(uint256)"));
        assertEq(logs[0].data, abi.encode(id));
        errataDigest[id] = keccak256(bytes(uri));
    }

    function transfer(bool isPaper, uint256 idSeed, uint256 who, bool safe) external {
        who = _mix(who);
        if ((isPaper ? papers.length : minted.length) == 0) return;
        EinCollection nft = isPaper ? EinCollection(paper) : EinCollection(tiles);
        uint256 id = isPaper ? papers[idSeed % papers.length] : uint256(minted[idSeed % minted.length]) + 1;
        address from = isPaper ? paperHolder[id] : places[uint64(id - 1)].holder;
        address caller = who % 4 == 0 ? _pick(who >> 8) : from;
        address to = _pick(who >> 16);
        bytes memory data = safe
            ? abi.encodeWithSignature("safeTransferFrom(address,address,uint256)", from, to, id)
            : abi.encodeWithSignature("transferFrom(address,address,uint256)", from, to, id);
        vm.prank(caller);
        (bool ok,) = address(nft).call(data);
        _outcome("transfer", ok, caller == from && (!safe || _accepts(to)));
        if (!ok) return;
        if (isPaper) paperHolder[id] = to;
        else places[uint64(id - 1)].holder = to;
        flagBits[address(nft)][id] = 0;
    }

    function setFlags(bool isPaper, uint256 idSeed, uint256 who, bool consent, bool governance) external {
        who = _mix(who);
        if ((isPaper ? papers.length : minted.length) == 0) return;
        EinCollection nft = isPaper ? EinCollection(paper) : EinCollection(tiles);
        uint256 id = isPaper ? papers[idSeed % papers.length] : uint256(minted[idSeed % minted.length]) + 1;
        address holder = isPaper ? paperHolder[id] : places[uint64(id - 1)].holder;
        address caller = who % 4 == 0 ? _pick(who >> 8) : holder;
        vm.prank(caller);
        (bool ok,) = address(nft).call(abi.encodeCall(EinCollection.setFlags, (id, consent, governance)));
        _outcome("setFlags", ok, caller == holder);
        if (ok) flagBits[address(nft)][id] = (consent ? 1 : 0) + (governance ? 2 : 0);
    }

    /// @dev Ownership wanders. Nothing in the accounting may follow it.
    function handOver(bool isPaper, uint256 who, bool accept) external {
        who = _mix(who);
        address nft = isPaper ? address(paper) : address(tiles);
        address next = who % 3 == 0 ? address(house) : actors[(who >> 8) % 2];
        address caller = (who >> 16) % 4 == 0 ? actors[0] : (accept ? pending[nft] : owners[nft]);
        // Nobody can send from the zero address, which is what an empty handover would otherwise name.
        if (caller == address(0)) caller = actors[1];
        bool expected = caller == (accept ? pending[nft] : owners[nft]);
        bytes memory data = accept
            ? abi.encodeWithSignature("acceptOwnership()")
            : abi.encodeWithSignature("transferOwnership(address)", next);
        vm.prank(caller);
        (bool ok,) = nft.call(data);
        _outcome("handOver", ok, expected);
        if (!ok) return;
        if (accept) (owners[nft], pending[nft]) = (caller, address(0));
        else pending[nft] = next;
    }

    /// @dev Ether that arrives without a call, as from SELFDESTRUCT or a block reward.
    function forceCredit(bool isPaper, uint256 amount) external {
        address nft = isPaper ? address(paper) : address(tiles);
        amount = amount % 1 ether;
        vm.deal(nft, nft.balance + amount);
        pendingCredit[nft] += amount;
        credited += amount;
    }

    function setTreasuryRefuses(uint256 seed) external {
        house.setRefuses(_mix(seed) % 8 == 0);
    }

    function sendEther(bool isPaper, uint256 who, uint256 value, bytes calldata data) external {
        address nft = isPaper ? address(paper) : address(tiles);
        // With any price but the right one there is no selector that may take it.
        value = 1 + value % PRICE;
        if (value == PRICE) ++value;
        vm.prank(actors[who % 4]);
        (bool ok,) = nft.call{value: value}(data);
        _outcome("sendEther", ok, false);
    }

    // ---- properties ----

    /// @dev Every wei a payer lost, and every wei forced in, is at the treasury or still unswept.
    function assertConservation() external view {
        assertEq(spent, (papers.length + minted.length) * PRICE);
        assertEq(address(paper).balance, pendingCredit[address(paper)]);
        assertEq(address(tiles).balance, pendingCredit[address(tiles)]);
        // The treasury's own re-entry attempts all fail, so it never spends.
        assertEq(address(house).balance + address(paper).balance + address(tiles).balance, spent + credited);
        uint256 funds;
        for (uint256 i; i < 4; ++i) {
            funds += actors[i].balance;
        }
        assertEq(funds + spent, 4_000_000 ether);
    }

    function assertNoReentry() external view {
        assertEq(house.breaches() + hostile.breaches(), 0);
        assertEq(paper.balanceOf(address(0xBEEF)) + tiles.balanceOf(address(0xBEEF)), 0);
        assertGe(house.attempts(), papers.length + minted.length);
    }

    function assertSupplyIsHeldByActors() external view {
        uint256 held;
        uint256 heldTiles;
        for (uint256 i; i < 4; ++i) {
            held += paper.balanceOf(actors[i]);
            heldTiles += tiles.balanceOf(actors[i]);
        }
        assertEq(held, paper.totalSupply());
        assertEq(held, papers.length);
        assertEq(heldTiles, tiles.totalSupply());
        assertEq(heldTiles, minted.length);
        assertLe(heldTiles, PLACES);
    }

    function assertPapers() external view {
        for (uint256 i; i < papers.length; ++i) {
            uint256 id = papers[i];
            IEinPaperProofNFT.Proof memory p = paper.proofOf(id);
            assertEq(id, uint256(keccak256(abi.encodePacked(p.merkle))));
            assertEq(keccak256(abi.encode(p, paper.packURI(id))), proofDigest[id]);
            assertEq(keccak256(bytes(paper.correctionsURI(id))), errataDigest[id]);
            assertEq(paper.ownerOf(id), paperHolder[id]);
            _assertFlags(paper, id);
        }
        // A minted paper is exactly its verified record, and that record never moves afterwards.
        for (uint256 i; i < ROOTS; ++i) {
            bytes32 merkle = _merkle(i);
            assertEq(paper.verifiedCommitment(merkle), commitment[merkle]);
            uint256 id = uint256(keccak256(abi.encode(merkle)));
            if (paperHolder[id] == address(0)) continue;
            assertEq(_commit(mintedTo[id], paper.proofOf(id)), commitment[merkle]);
            assertEq(paper.packURI(id), vm.toString(paper.proofOf(id).lean));
        }
    }

    function assertForest() external view {
        uint256 roots;
        uint256 consumed;
        for (uint256 i; i < minted.length; ++i) {
            uint64 place = minted[i];
            uint256 id = uint256(place) + 1;
            (uint64 stored, uint256 parent, uint8 mask) = tiles.tile(id);
            assertEq(stored, place);
            assertLt(stored, CAP);
            assertEq(parent, places[place].parent);
            assertEq(mask, places[place].mask);
            assertEq(tiles.ownerOf(id), places[place].holder);
            _assertFlags(tiles, id);
            uint256 bits;
            for (uint256 s; s < 8; ++s) {
                bits += (mask >> s) & 1;
            }
            assertLe(bits, 6);
            assertEq(mask % 2, 1);
            consumed += bits - 1;
            if (parent == 0) ++roots;
            // Lineage ends at a root: no tile descends from itself.
            for (uint256 steps; parent != 0; ++steps) {
                assertLt(steps, minted.length, "lineage cycle");
                (, parent,) = tiles.tile(parent);
            }
        }
        assertEq(roots + consumed, minted.length, "a consumed slot without its child");
        for (uint256 i; i < PLACES; ++i) {
            assertEq(tiles.occupied(_place(i)), places[_place(i)].holder != address(0));
        }
    }

    function assertConfigurationIsPermanent() external view {
        for (uint256 i; i < PLACES; ++i) {
            assertEq(_rowDigest(_place(i)), rowDigest[_place(i)]);
        }
        _assertTerms(paper);
        _assertTerms(tiles);
        assertEq(paper.treasury(), address(house));
        assertEq(tiles.treasury(), address(house));
        assertEq(paper.mintPrice(), PRICE);
        assertEq(tiles.mintPrice(), PRICE);
    }

    function _assertTerms(EinCollection nft) private view {
        assertEq(nft.owner(), owners[address(nft)]);
        assertEq(nft.pendingOwner(), pending[address(nft)]);
        (address to, uint256 amount) = nft.royaltyInfo(1, 10_000);
        assertEq(to, address(house));
        assertEq(amount, 200);
    }

    function _assertFlags(EinCollection nft, uint256 id) private view {
        (bool consent, bool governance) = nft.flags(id);
        assertEq((consent ? 1 : 0) + (governance ? 2 : 0), flagBits[address(nft)][id]);
    }
}
