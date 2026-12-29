// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC4906} from "@openzeppelin/contracts/interfaces/IERC4906.sol";
import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC2981} from "@openzeppelin/contracts/token/common/ERC2981.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @dev Both editions use one Safe at deployment. Ownership handover never changes payment destinations.
abstract contract EinCollection is IERC4906, ERC721, ERC2981, Ownable2Step, ReentrancyGuard {
    string internal constant LICENCE = "CC BY-NC 4.0; commercial licensing on application";
    address internal immutable _treasury;
    uint256 internal immutable _price;
    uint256 public totalSupply;

    struct Flags {
        bool consent;
        bool governance;
    }

    mapping(uint256 tokenId => Flags) public flags;

    event FlagsSet(uint256 indexed tokenId, bool consent, bool governance);

    error NotHolder();
    error WrongPrice(uint256 expected, uint256 supplied);
    error TreasuryPaymentFailed();
    error DirectPaymentRejected();

    constructor(string memory name_, string memory symbol_, address houseSafe, uint256 price)
        ERC721(name_, symbol_)
        Ownable(houseSafe)
    {
        // Ownable has validated and installed the initial owner.
        _treasury = owner();
        _price = price;
        _setDefaultRoyalty(_treasury, 1);
    }

    /// @dev 200 / 10,000 reduces to 1 / 50. ERC2981 multiplies by just 1 even at uint256.max.
    function _feeDenominator() internal pure override returns (uint96) {
        return 50;
    }

    function supportsInterface(bytes4 interfaceId) public view override(IERC165, ERC721, ERC2981) returns (bool) {
        return interfaceId == 0x49064906 || super.supportsInterface(interfaceId);
    }

    modifier exactPrice() {
        if (msg.value != _price) revert WrongPrice(_price, msg.value);
        _;
    }

    /// @dev Always reached under nonReentrant, after the edition's state has been written.
    function _issue(address to, uint256 tokenId) internal {
        ++totalSupply;
        _safeMint(to, tokenId);

        // A forced credit must neither block all future mints nor leave dust behind.
        uint256 amount = address(this).balance;
        if (amount != 0) {
            (bool paid,) = _treasury.call{value: amount}("");
            if (!paid || address(this).balance > 0) revert TreasuryPaymentFailed();
        }
    }

    /// @notice Opt-ins belong to the current holder only. They grant no contract privileges.
    function setFlags(uint256 tokenId, bool consent, bool governance) external {
        if (ownerOf(tokenId) != msg.sender) revert NotHolder();
        flags[tokenId] = Flags(consent, governance);
        emit FlagsSet(tokenId, consent, governance);
    }

    function _update(address to, uint256 tokenId, address auth) internal override returns (address from) {
        from = super._update(to, tokenId, auth);
        if (from != address(0)) delete flags[tokenId];
    }

    receive() external payable {
        revert DirectPaymentRejected();
    }

    fallback() external payable {
        revert DirectPaymentRejected();
    }
}
