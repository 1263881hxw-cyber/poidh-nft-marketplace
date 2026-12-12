// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {PoidhMarketplace} from "../contracts/PoidhMarketplace.sol";
import {TestLite} from "./Vm.sol";
import {
    MockERC721,
    MockRoyaltyERC721,
    ReentrantERC721,
    RejectingReceiver,
    ReentrantWithdrawer
} from "./mocks/Mocks.sol";

contract PoidhMarketplaceTest is TestLite {
    PoidhMarketplace internal market;
    MockERC721 internal nft; // collection0, no royalties
    MockRoyaltyERC721 internal royaltyNft; // collection1, ERC2981
    MockERC721 internal unsupported;

    address internal seller = address(0x5E11E2);
    address internal buyer = address(0xB012E2);
    address internal royaltyReceiver = address(0x20A17);
    address internal stranger = address(0x57A9E2);

    uint256 internal constant PRICE = 1 ether;

    function setUp() public {
        nft = new MockERC721();
        royaltyNft = new MockRoyaltyERC721();
        unsupported = new MockERC721();
        market = new PoidhMarketplace([address(nft), address(royaltyNft), address(0)]);
        vm.deal(buyer, 100 ether);
        vm.deal(seller, 10 ether);
        vm.deal(stranger, 10 ether);
    }

    function _listAsSeller(MockERC721 token, uint256 tokenId, uint256 price) internal {
        token.mint(seller, tokenId);
        vm.startPrank(seller);
        token.setApprovalForAll(address(market), true);
        market.list(address(token), tokenId, price);
        vm.stopPrank();
    }

    // ---------- constructor / configuration ----------

    function testConstructorSetsCollections() public view {
        assertEq(market.collection0(), address(nft), "collection0");
        assertEq(market.collection1(), address(royaltyNft), "collection1");
        assertEq(market.collection2(), address(0), "collection2 empty");
        assertTrue(market.isSupported(address(nft)), "nft supported");
        assertTrue(market.isSupported(address(royaltyNft)), "royalty supported");
        assertFalse(market.isSupported(address(unsupported)), "unsupported");
        assertFalse(market.isSupported(address(0)), "zero never supported");
    }

    function testConstructorRevertsWithNoCollections() public {
        vm.expectRevert();
        new PoidhMarketplace([address(0), address(0), address(0)]);
    }

    // ---------- listing ----------

    function testListEscrowsNft() public {
        _listAsSeller(nft, 1, PRICE);
        assertEq(nft.ownerOf(1), address(market), "nft escrowed");
        (address s, uint256 p) = market.listings(address(nft), 1);
        assertEq(s, seller, "seller recorded");
        assertEq(p, PRICE, "price recorded");
    }

    function testListUnsupportedCollectionReverts() public {
        unsupported.mint(seller, 1);
        vm.startPrank(seller);
        unsupported.setApprovalForAll(address(market), true);
        vm.expectRevert();
        market.list(address(unsupported), 1, PRICE);
        vm.stopPrank();
    }

    function testListZeroPriceReverts() public {
        nft.mint(seller, 1);
        vm.startPrank(seller);
        nft.setApprovalForAll(address(market), true);
        vm.expectRevert();
        market.list(address(nft), 1, 0);
        vm.stopPrank();
    }

    function testListNotOwnedReverts() public {
        nft.mint(stranger, 1);
        vm.startPrank(seller);
        nft.setApprovalForAll(address(market), true);
        vm.expectRevert();
        market.list(address(nft), 1, PRICE);
        vm.stopPrank();
        // No phantom listing left behind.
        (address s,) = market.listings(address(nft), 1);
        assertEq(s, address(0), "no listing after failed list");
    }

    function testListWithoutApprovalReverts() public {
        nft.mint(seller, 1);
        vm.prank(seller);
        vm.expectRevert();
        market.list(address(nft), 1, PRICE);
    }

    function testDoubleListReverts() public {
        _listAsSeller(nft, 1, PRICE);
        vm.prank(seller);
        vm.expectRevert();
        market.list(address(nft), 1, PRICE);
    }

    function testRelistAfterCancel() public {
        _listAsSeller(nft, 1, PRICE);
        vm.prank(seller);
        market.cancel(address(nft), 1);
        vm.prank(seller);
        market.list(address(nft), 1, 2 ether);
        (address s, uint256 p) = market.listings(address(nft), 1);
        assertEq(s, seller, "relisted seller");
        assertEq(p, 2 ether, "relisted price");
    }

    // ---------- cancel ----------

    function testCancelReturnsNft() public {
        _listAsSeller(nft, 1, PRICE);
        vm.prank(seller);
        market.cancel(address(nft), 1);
        assertEq(nft.ownerOf(1), seller, "nft returned");
        (address s,) = market.listings(address(nft), 1);
        assertEq(s, address(0), "listing cleared");
    }

    function testCancelByStrangerReverts() public {
        _listAsSeller(nft, 1, PRICE);
        vm.prank(stranger);
        vm.expectRevert();
        market.cancel(address(nft), 1);
        assertEq(nft.ownerOf(1), address(market), "still escrowed");
    }

    function testCancelNotListedReverts() public {
        vm.prank(seller);
        vm.expectRevert();
        market.cancel(address(nft), 404);
    }

    // ---------- buy / pull payments ----------

    function testBuyCreditsSellerPullPayment() public {
        _listAsSeller(nft, 1, PRICE);
        uint256 sellerBefore = seller.balance;
        vm.prank(buyer);
        market.buy{value: PRICE}(address(nft), 1);

        assertEq(nft.ownerOf(1), buyer, "buyer owns nft");
        // Pull payment: nothing was pushed to the seller during purchase.
        assertEq(seller.balance, sellerBefore, "no push payment");
        assertEq(market.pendingWithdrawals(seller), PRICE, "seller credited full price");
        assertEq(address(market).balance, PRICE, "eth held by contract");
        (address s,) = market.listings(address(nft), 1);
        assertEq(s, address(0), "listing cleared");
    }

    function testBuyWrongPaymentReverts() public {
        _listAsSeller(nft, 1, PRICE);
        vm.startPrank(buyer);
        vm.expectRevert();
        market.buy{value: PRICE - 1}(address(nft), 1);
        vm.expectRevert();
        market.buy{value: PRICE + 1}(address(nft), 1);
        vm.expectRevert();
        market.buy{value: 0}(address(nft), 1);
        vm.stopPrank();
        assertEq(nft.ownerOf(1), address(market), "still escrowed");
    }

    function testBuyNotListedReverts() public {
        vm.prank(buyer);
        vm.expectRevert();
        market.buy{value: PRICE}(address(nft), 404);
    }

    function testBuyTwiceReverts() public {
        _listAsSeller(nft, 1, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(nft), 1);
        vm.prank(stranger);
        vm.expectRevert();
        market.buy{value: PRICE}(address(nft), 1);
    }

    function testBuyOwnListing() public {
        // Self-purchase is harmless: seller pays themselves via pull credit.
        _listAsSeller(nft, 1, PRICE);
        vm.prank(seller);
        market.buy{value: PRICE}(address(nft), 1);
        assertEq(nft.ownerOf(1), seller, "nft back with seller");
        assertEq(market.pendingWithdrawals(seller), PRICE, "credited back");
    }

    // ---------- royalties ----------

    function testBuyWithRoyaltySplitsProceeds() public {
        royaltyNft.setRoyalty(royaltyReceiver, 1000); // 10%
        _listAsSeller(royaltyNft, 7, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(royaltyNft), 7);
        assertEq(market.pendingWithdrawals(royaltyReceiver), 0.1 ether, "royalty credited");
        assertEq(market.pendingWithdrawals(seller), 0.9 ether, "seller credited remainder");
        assertEq(address(market).balance, PRICE, "credits sum to price");
    }

    function testRoyaltyReceiverEqualsSeller() public {
        royaltyNft.setRoyalty(seller, 2500); // 25% to seller themselves
        _listAsSeller(royaltyNft, 7, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(royaltyNft), 7);
        assertEq(market.pendingWithdrawals(seller), PRICE, "seller gets everything");
    }

    function testRevertingRoyaltyDoesNotBlockSale() public {
        royaltyNft.setRoyalty(royaltyReceiver, 1000);
        royaltyNft.setRoyaltyMode(true, false, false);
        _listAsSeller(royaltyNft, 7, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(royaltyNft), 7);
        assertEq(nftOwner(royaltyNft, 7), buyer, "sale completed");
        assertEq(market.pendingWithdrawals(seller), PRICE, "seller full price");
        assertEq(market.pendingWithdrawals(royaltyReceiver), 0, "no royalty");
    }

    function testOverPriceRoyaltyIgnored() public {
        royaltyNft.setRoyalty(royaltyReceiver, 1000);
        royaltyNft.setRoyaltyMode(false, true, false);
        _listAsSeller(royaltyNft, 7, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(royaltyNft), 7);
        assertEq(market.pendingWithdrawals(seller), PRICE, "seller full price");
        assertEq(market.pendingWithdrawals(royaltyReceiver), 0, "hostile royalty ignored");
    }

    function testZeroReceiverRoyaltyIgnored() public {
        royaltyNft.setRoyalty(royaltyReceiver, 1000);
        royaltyNft.setRoyaltyMode(false, false, true);
        _listAsSeller(royaltyNft, 7, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(royaltyNft), 7);
        assertEq(market.pendingWithdrawals(seller), PRICE, "seller full price");
        assertEq(market.pendingWithdrawals(address(0)), 0, "nothing credited to zero");
    }

    function testRoyaltyReceiverIsMarketplaceIgnored() public {
        royaltyNft.setRoyalty(address(market), 1000);
        _listAsSeller(royaltyNft, 7, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(royaltyNft), 7);
        assertEq(market.pendingWithdrawals(seller), PRICE, "seller full price");
        assertEq(market.pendingWithdrawals(address(market)), 0, "nothing locked in market");
    }

    function nftOwner(MockERC721 token, uint256 tokenId) internal view returns (address) {
        return token.ownerOf(tokenId);
    }

    // ---------- withdraw ----------

    function testWithdrawPaysOut() public {
        _listAsSeller(nft, 1, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(nft), 1);
        uint256 before = seller.balance;
        vm.prank(seller);
        market.withdraw();
        assertEq(seller.balance, before + PRICE, "seller paid");
        assertEq(market.pendingWithdrawals(seller), 0, "credit cleared");
        assertEq(address(market).balance, 0, "contract empty");
    }

    function testWithdrawNothingReverts() public {
        vm.prank(stranger);
        vm.expectRevert();
        market.withdraw();
    }

    function testDoubleWithdrawReverts() public {
        _listAsSeller(nft, 1, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(nft), 1);
        vm.startPrank(seller);
        market.withdraw();
        vm.expectRevert();
        market.withdraw();
        vm.stopPrank();
    }

    function testWithdrawAccumulatesMultipleSales() public {
        _listAsSeller(nft, 1, PRICE);
        _listAsSeller(nft, 2, 3 ether);
        vm.startPrank(buyer);
        market.buy{value: PRICE}(address(nft), 1);
        market.buy{value: 3 ether}(address(nft), 2);
        vm.stopPrank();
        assertEq(market.pendingWithdrawals(seller), 4 ether, "accumulated");
        uint256 before = seller.balance;
        vm.prank(seller);
        market.withdraw();
        assertEq(seller.balance, before + 4 ether, "paid accumulated");
    }

    function testRejectingReceiverKeepsCredit() public {
        RejectingReceiver rejecter = new RejectingReceiver();
        royaltyNft.setRoyalty(address(rejecter), 1000);
        _listAsSeller(royaltyNft, 7, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(royaltyNft), 7);
        assertEq(market.pendingWithdrawals(address(rejecter)), 0.1 ether, "royalty credited");
        vm.expectRevert();
        rejecter.callWithdraw(address(market));
        // Credit survives the failed withdrawal; seller unaffected.
        assertEq(market.pendingWithdrawals(address(rejecter)), 0.1 ether, "credit intact");
        vm.prank(seller);
        market.withdraw();
        assertEq(market.pendingWithdrawals(seller), 0, "seller withdrew fine");
    }

    // ---------- reentrancy ----------

    function testReentrantTokenCannotReenterDuringBuy() public {
        ReentrantERC721 evil = new ReentrantERC721();
        PoidhMarketplace m2 = new PoidhMarketplace([address(evil), address(0), address(0)]);
        evil.mint(seller, 1);
        vm.startPrank(seller);
        evil.setApprovalForAll(address(m2), true);
        m2.list(address(evil), 1, PRICE);
        vm.stopPrank();
        vm.deal(address(evil), PRICE);
        evil.arm(address(m2), 1, PRICE);
        vm.prank(buyer);
        m2.buy{value: PRICE}(address(evil), 1);
        assertFalse(evil.reentrySucceeded(), "reentry blocked");
        assertEq(evil.ownerOf(1), buyer, "buyer got nft");
        assertEq(m2.pendingWithdrawals(seller), PRICE, "seller credited once");
    }

    function testReentrantTokenCannotReenterDuringList() public {
        ReentrantERC721 evil = new ReentrantERC721();
        PoidhMarketplace m2 = new PoidhMarketplace([address(evil), address(0), address(0)]);
        evil.mint(seller, 1);
        vm.deal(address(evil), PRICE);
        evil.arm(address(m2), 1, PRICE);
        vm.startPrank(seller);
        evil.setApprovalForAll(address(m2), true);
        m2.list(address(evil), 1, PRICE);
        vm.stopPrank();
        assertFalse(evil.reentrySucceeded(), "reentry blocked");
        assertEq(evil.ownerOf(1), address(m2), "escrowed");
    }

    function testReentrantWithdrawBlocked() public {
        ReentrantWithdrawer attacker = new ReentrantWithdrawer();
        royaltyNft.setRoyalty(address(attacker), 5000); // 50%
        _listAsSeller(royaltyNft, 7, PRICE);
        vm.prank(buyer);
        market.buy{value: PRICE}(address(royaltyNft), 7);
        attacker.attack(address(market));
        assertFalse(attacker.reentrySucceeded(), "withdraw reentry blocked");
        assertEq(address(attacker).balance, 0.5 ether, "paid exactly once");
        assertEq(market.pendingWithdrawals(address(attacker)), 0, "credit cleared");
    }

    // ---------- accounting invariant (fuzz-ish sweep) ----------

    function testAccountingInvariantAcrossPrices() public {
        royaltyNft.setRoyalty(royaltyReceiver, 333); // 3.33%
        uint256[5] memory prices = [uint256(1), 12345, 0.001 ether, 1 ether, 17.31 ether];
        uint256 totalIn;
        for (uint256 i = 0; i < prices.length; i++) {
            _listAsSeller(royaltyNft, 100 + i, prices[i]);
            vm.prank(buyer);
            market.buy{value: prices[i]}(address(royaltyNft), 100 + i);
            totalIn += prices[i];
            uint256 credited = market.pendingWithdrawals(seller) + market.pendingWithdrawals(royaltyReceiver);
            assertEq(credited, totalIn, "credits always equal payments");
            assertEq(address(market).balance, totalIn, "balance backs credits");
        }
    }
}
