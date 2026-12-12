// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Minimal ERC721 mock with approvals, for marketplace unit tests.
contract MockERC721 {
    string public name = "Mock poidh";
    string public symbol = "MOCK";
    mapping(uint256 => address) internal _owners;
    mapping(address => mapping(address => bool)) public isApprovedForAll;
    mapping(uint256 => address) public getApproved;

    function mint(address to, uint256 tokenId) external {
        require(_owners[tokenId] == address(0), "exists");
        _owners[tokenId] = to;
    }

    function ownerOf(uint256 tokenId) public view returns (address) {
        address o = _owners[tokenId];
        require(o != address(0), "nonexistent");
        return o;
    }

    function approve(address spender, uint256 tokenId) external {
        require(msg.sender == _owners[tokenId], "not owner");
        getApproved[tokenId] = spender;
    }

    function setApprovalForAll(address operator, bool approved) external {
        isApprovedForAll[msg.sender][operator] = approved;
    }

    function transferFrom(address from, address to, uint256 tokenId) public virtual {
        require(_owners[tokenId] == from, "not owner");
        require(
            msg.sender == from || getApproved[tokenId] == msg.sender || isApprovedForAll[from][msg.sender],
            "not approved"
        );
        getApproved[tokenId] = address(0);
        _owners[tokenId] = to;
    }

    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x80ac58cd || id == 0x01ffc9a7; // ERC721, ERC165
    }
}

/// @notice ERC721 + ERC2981 mock with configurable royalty behaviour,
///         including hostile modes (over-price royalty, reverting royalty).
contract MockRoyaltyERC721 is MockERC721 {
    address public royaltyReceiver;
    uint256 public royaltyBps; // basis points of sale price
    bool public royaltyReverts;
    bool public royaltyOverPrice;
    bool public royaltyZeroReceiver;

    function setRoyalty(address receiver, uint256 bps) external {
        royaltyReceiver = receiver;
        royaltyBps = bps;
    }

    function setRoyaltyMode(bool reverts_, bool overPrice, bool zeroReceiver) external {
        royaltyReverts = reverts_;
        royaltyOverPrice = overPrice;
        royaltyZeroReceiver = zeroReceiver;
    }

    function royaltyInfo(uint256, uint256 salePrice) external view returns (address, uint256) {
        require(!royaltyReverts, "royalty boom");
        if (royaltyOverPrice) return (royaltyReceiver, salePrice + 1);
        if (royaltyZeroReceiver) return (address(0), salePrice / 10);
        return (royaltyReceiver, (salePrice * royaltyBps) / 10_000);
    }
}

/// @notice Hostile token that tries to reenter the marketplace during
///         transferFrom (both list and buy paths).
interface IMarketplaceLike {
    function buy(address collection, uint256 tokenId) external payable;
    function cancel(address collection, uint256 tokenId) external;
    function withdraw() external;
}

contract ReentrantERC721 is MockERC721 {
    IMarketplaceLike public target;
    bool public armed;
    uint256 public attackTokenId;
    uint256 public attackPrice;
    bool public reentrySucceeded;

    function arm(address target_, uint256 tokenId, uint256 price) external {
        target = IMarketplaceLike(target_);
        attackTokenId = tokenId;
        attackPrice = price;
        armed = true;
    }

    function transferFrom(address from, address to, uint256 tokenId) public override {
        super.transferFrom(from, to, tokenId);
        if (armed && msg.sender == address(target)) {
            armed = false;
            // Try every state-changing entry point mid-transfer.
            try target.buy{value: attackPrice}(address(this), attackTokenId) {
                reentrySucceeded = true;
            } catch {}
            try target.cancel(address(this), attackTokenId) {
                reentrySucceeded = true;
            } catch {}
            try target.withdraw() {
                reentrySucceeded = true;
            } catch {}
        }
    }

    receive() external payable {}
}

/// @notice Seller/royalty receiver that rejects ETH (withdraw must fail
///         cleanly and leave the credit intact) and one that reenters
///         withdraw from its receive hook.
contract RejectingReceiver {
    function callWithdraw(address market) external {
        IMarketplaceLike(market).withdraw();
    }

    receive() external payable {
        revert("no eth");
    }
}

contract ReentrantWithdrawer {
    IMarketplaceLike public target;
    bool public reentrySucceeded;

    function attack(address market) external {
        target = IMarketplaceLike(market);
        target.withdraw();
    }

    receive() external payable {
        try target.withdraw() {
            reentrySucceeded = true;
        } catch {}
    }
}
