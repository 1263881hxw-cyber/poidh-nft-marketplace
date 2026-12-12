// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Minimal ERC721 interface used by the marketplace.
interface IERC721 {
    function transferFrom(address from, address to, uint256 tokenId) external;
    function ownerOf(uint256 tokenId) external view returns (address);
}

/// @notice ERC2981 royalty interface (optional per collection).
interface IERC2981 {
    function royaltyInfo(uint256 tokenId, uint256 salePrice)
        external
        view
        returns (address receiver, uint256 royaltyAmount);
}

/// @title PoidhMarketplace
/// @notice A simple, immutable, permissionless NFT marketplace for a fixed set
///         of poidh NFT collections (at most three, set once at deployment).
///
/// @dev Design guarantees:
///      - Immutable: the supported collections are `immutable` variables set in
///        the constructor. There is no owner, no admin function, no pause, no
///        upgrade proxy and no way for anyone (including the deployer) to seize
///        escrowed NFTs or withdraw another user's funds.
///      - Escrow listings: listing transfers the NFT into this contract; it can
///        only leave via `cancel` (back to the seller) or `buy` (to the buyer).
///      - Pull payments only: sale proceeds and royalties are credited to
///        `pendingWithdrawals` and claimed via `withdraw`. No ETH is ever sent
///        during a purchase.
///      - No marketplace fee. ERC2981 royalties are respected when the
///        collection supports them, capped at the sale price.
///      - Plain `transferFrom` is used instead of `safeTransferFrom`, so no
///        receiver hooks run during list/cancel/buy. Combined with
///        checks-effects-interactions ordering and a reentrancy guard, there is
///        no callback surface during state transitions.
///      - Exact-price purchases: `buy` requires `msg.value == price`, so no
///        change/refund handling exists and no ETH can be trapped by overpaying.
///
///      Known inherent limitations (standard for immutable escrow markets):
///      - NFTs sent directly to this contract outside `list` cannot be recovered
///        (there is deliberately no admin rescue function).
///      - ETH force-sent via `selfdestruct`/`coinbase` cannot be recovered;
///        it is not credited to anyone and does not affect user balances.
///      - If a royalty receiver or seller is a contract that rejects ETH, its
///        own withdrawal will revert until it can receive ETH; other users are
///        unaffected because withdrawals are strictly per-account.
contract PoidhMarketplace {
    struct Listing {
        address seller;
        uint256 price;
    }

    /// @notice Supported collections. `address(0)` slots are unused.
    address public immutable collection0;
    address public immutable collection1;
    address public immutable collection2;

    /// @notice Active listings: collection => tokenId => listing.
    ///         A listing with `seller == address(0)` does not exist.
    mapping(address => mapping(uint256 => Listing)) public listings;

    /// @notice ETH owed to each account (sale proceeds + royalties), pull-style.
    mapping(address => uint256) public pendingWithdrawals;

    uint256 private _reentrancyLock = 1;

    event Listed(address indexed collection, uint256 indexed tokenId, address indexed seller, uint256 price);
    event Cancelled(address indexed collection, uint256 indexed tokenId, address indexed seller);
    event Purchased(
        address indexed collection,
        uint256 indexed tokenId,
        address seller,
        address indexed buyer,
        uint256 price,
        address royaltyReceiver,
        uint256 royaltyAmount
    );
    event Withdrawn(address indexed account, uint256 amount);

    error UnsupportedCollection(address collection);
    error ZeroPrice();
    error AlreadyListed(address collection, uint256 tokenId);
    error NotListed(address collection, uint256 tokenId);
    error NotSeller(address collection, uint256 tokenId);
    error WrongPayment(uint256 expected, uint256 actual);
    error NothingToWithdraw();
    error WithdrawalFailed();
    error ReentrantCall();
    error NoCollections();

    modifier nonReentrant() {
        if (_reentrancyLock != 1) revert ReentrantCall();
        _reentrancyLock = 2;
        _;
        _reentrancyLock = 1;
    }

    /// @param collections_ Up to three collection addresses; pass `address(0)`
    ///        for unused slots. At least one must be non-zero. Duplicate or
    ///        zero slots are harmless (zero is never a supported collection
    ///        because `list` also requires the caller to own the token, and no
    ///        token exists at `address(0)`; the explicit check below covers it).
    constructor(address[3] memory collections_) {
        if (collections_[0] == address(0) && collections_[1] == address(0) && collections_[2] == address(0)) {
            revert NoCollections();
        }
        collection0 = collections_[0];
        collection1 = collections_[1];
        collection2 = collections_[2];
    }

    /// @notice Whether `collection` is one of the immutable supported collections.
    function isSupported(address collection) public view returns (bool) {
        return collection != address(0)
            && (collection == collection0 || collection == collection1 || collection == collection2);
    }

    /// @notice The three collection slots (unused slots are `address(0)`).
    function collections() external view returns (address[3] memory) {
        return [collection0, collection1, collection2];
    }

    /// @notice List `tokenId` of `collection` for `price` wei. The NFT is moved
    ///         into escrow by this contract. Caller must own the NFT and have
    ///         approved this contract (approve or setApprovalForAll).
    function list(address collection, uint256 tokenId, uint256 price) external nonReentrant {
        if (!isSupported(collection)) revert UnsupportedCollection(collection);
        if (price == 0) revert ZeroPrice();
        Listing storage listing = listings[collection][tokenId];
        if (listing.seller != address(0)) revert AlreadyListed(collection, tokenId);

        // Effects before interaction: even if the token contract misbehaves,
        // the listing slot is already taken.
        listing.seller = msg.sender;
        listing.price = price;

        IERC721(collection).transferFrom(msg.sender, address(this), tokenId);

        emit Listed(collection, tokenId, msg.sender, price);
    }

    /// @notice Cancel an active listing and recover the escrowed NFT.
    ///         Only the seller can cancel.
    function cancel(address collection, uint256 tokenId) external nonReentrant {
        Listing storage listing = listings[collection][tokenId];
        address seller = listing.seller;
        if (seller == address(0)) revert NotListed(collection, tokenId);
        if (seller != msg.sender) revert NotSeller(collection, tokenId);

        delete listings[collection][tokenId];

        IERC721(collection).transferFrom(address(this), seller, tokenId);

        emit Cancelled(collection, tokenId, seller);
    }

    /// @notice Buy a listed NFT for exactly its listing price.
    ///         Proceeds (minus any ERC2981 royalty) are credited to the seller
    ///         and the royalty receiver in `pendingWithdrawals`; nothing is
    ///         sent out during the purchase.
    function buy(address collection, uint256 tokenId) external payable nonReentrant {
        Listing storage listing = listings[collection][tokenId];
        address seller = listing.seller;
        uint256 price = listing.price;
        if (seller == address(0)) revert NotListed(collection, tokenId);
        if (msg.value != price) revert WrongPayment(price, msg.value);

        // Effects first: the listing is gone before any external call, so the
        // same NFT can never be sold twice.
        delete listings[collection][tokenId];

        (address royaltyReceiver, uint256 royaltyAmount) = _royalty(collection, tokenId, price);
        if (royaltyAmount > 0) {
            pendingWithdrawals[royaltyReceiver] += royaltyAmount;
        }
        pendingWithdrawals[seller] += price - royaltyAmount;

        IERC721(collection).transferFrom(address(this), msg.sender, tokenId);

        emit Purchased(collection, tokenId, seller, msg.sender, price, royaltyReceiver, royaltyAmount);
    }

    /// @notice Withdraw all ETH owed to the caller (sale proceeds + royalties).
    function withdraw() external nonReentrant {
        uint256 amount = pendingWithdrawals[msg.sender];
        if (amount == 0) revert NothingToWithdraw();
        pendingWithdrawals[msg.sender] = 0;

        (bool ok,) = msg.sender.call{value: amount}("");
        if (!ok) revert WithdrawalFailed();

        emit Withdrawn(msg.sender, amount);
    }

    /// @dev Reads ERC2981 royalty info defensively: any failure, zero receiver,
    ///      or amount above the sale price results in a zero royalty rather
    ///      than blocking the sale or over-crediting. The royalty is therefore
    ///      always in `[0, price]`, so `price - royaltyAmount` cannot underflow
    ///      and total credits always equal `msg.value`.
    function _royalty(address collection, uint256 tokenId, uint256 price)
        internal
        view
        returns (address receiver, uint256 amount)
    {
        try IERC2981(collection).royaltyInfo(tokenId, price) returns (address r, uint256 a) {
            // Receiver must be a real, claimable account: not zero and not this
            // contract (which could never call withdraw on itself).
            if (r != address(0) && r != address(this) && a <= price) {
                return (r, a);
            }
        } catch {
            // Collection does not support ERC2981 (or reverts): no royalty.
        }
        return (address(0), 0);
    }
}
