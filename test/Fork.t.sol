// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {PoidhMarketplace, IERC721, IERC2981} from "../contracts/PoidhMarketplace.sol";
import {TestLite} from "./Vm.sol";

interface IERC721Full is IERC721 {
    function approve(address spender, uint256 tokenId) external;
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
    function name() external view returns (string memory);
    function symbol() external view returns (string memory);
}

/// @notice Fork tests against the six live poidh collections named in the
///         bounty. Each test forks the production network (read-only RPC),
///         deploys a fresh marketplace configured exactly as production will
///         be, then runs a full list -> buy -> withdraw cycle using a real
///         token and its real current owner (impersonated via prank on the
///         fork only; nothing touches the live chain).
///
///         Run: forge test --match-contract ForkTest -vv
///         RPC URLs can be overridden via ETH_RPC_URL / BASE_RPC_URL /
///         ARBITRUM_RPC_URL environment variables.
contract ForkTest is TestLite {
    address internal constant ARB_V1 = 0xdfFE8A4a4103f968Ffd61fd082D08c41dCf9b940;
    address internal constant V2 = 0xDdfb1A53E7b73Dba09f79FCA24765C593D447a80; // Arbitrum + Base
    address internal constant V3 = 0x27E117Cc9A8DA363442e7Bd0618939E3EEEACF6A; // Arbitrum + Base
    address internal constant ETH_V3 = 0x9c5F45D5e1382e4058D334d93C6c01442012a4D9;

    address internal buyer = address(0xB012E2);
    uint256 internal constant PRICE = 0.01 ether;

    function _fork(string memory envName, string memory fallbackUrl) internal {
        vm.createSelectFork(vm.envOr(envName, fallbackUrl));
    }

    /// @dev Full lifecycle against one live collection. Royalty expectation is
    ///      derived from the collection itself: if royaltyInfo works, the
    ///      split must match it exactly; if it reverts (v3), seller gets 100%.
    function _lifecycle(PoidhMarketplace market, address collection, uint256 tokenId) internal {
        uint256 balanceBefore = address(market).balance;
        IERC721Full nft = IERC721Full(collection);
        assertTrue(nft.supportsInterface(0x80ac58cd), "collection is ERC721");
        address owner = nft.ownerOf(tokenId);
        assertTrue(owner != address(0), "token exists");

        // Expected royalty, read from the live collection.
        address royaltyReceiver;
        uint256 royaltyAmount;
        try IERC2981(collection).royaltyInfo(tokenId, PRICE) returns (address r, uint256 a) {
            if (r != address(0) && a <= PRICE) {
                royaltyReceiver = r;
                royaltyAmount = a;
            }
        } catch {}

        // List (escrow) as the real owner.
        vm.startPrank(owner);
        nft.approve(address(market), tokenId);
        market.list(collection, tokenId, PRICE);
        vm.stopPrank();
        assertEq(nft.ownerOf(tokenId), address(market), "escrowed on fork");

        // Buy with exact payment; proceeds must be pull-credited, not pushed.
        vm.deal(buyer, 1 ether);
        uint256 ownerBefore = owner.balance;
        vm.prank(buyer);
        market.buy{value: PRICE}(collection, tokenId);
        assertEq(nft.ownerOf(tokenId), buyer, "buyer owns token");
        assertEq(owner.balance, ownerBefore, "no push payment to seller");
        assertEq(market.pendingWithdrawals(owner), PRICE - royaltyAmount, "seller credit");
        if (royaltyAmount > 0) {
            assertEq(market.pendingWithdrawals(royaltyReceiver), royaltyAmount, "royalty credit");
        }

        // Withdraw seller proceeds.
        if (PRICE - royaltyAmount > 0) {
            vm.prank(owner);
            market.withdraw();
            assertEq(owner.balance, ownerBefore + PRICE - royaltyAmount, "seller withdrew");
        }
        // Only the royalty credit remains in the contract (relative to any
        // pre-existing balance at the deterministic fork deploy address).
        assertEq(address(market).balance, balanceBefore + royaltyAmount, "only royalty remains");
    }

    function _cancelCycle(PoidhMarketplace market, address collection, uint256 tokenId) internal {
        IERC721Full nft = IERC721Full(collection);
        address owner = nft.ownerOf(tokenId);
        vm.startPrank(owner);
        nft.approve(address(market), tokenId);
        market.list(collection, tokenId, PRICE);
        market.cancel(collection, tokenId);
        vm.stopPrank();
        assertEq(nft.ownerOf(tokenId), owner, "cancel returned token");
    }

    // ---------- Arbitrum: v1 + v2 + v3 ----------

    function testForkArbitrumV1() public {
        _fork("ARBITRUM_RPC_URL", "https://arb1.arbitrum.io/rpc");
        PoidhMarketplace market = new PoidhMarketplace([ARB_V1, V2, V3]);
        _lifecycle(market, ARB_V1, 1);
    }

    function testForkArbitrumV2() public {
        _fork("ARBITRUM_RPC_URL", "https://arb1.arbitrum.io/rpc");
        PoidhMarketplace market = new PoidhMarketplace([ARB_V1, V2, V3]);
        _lifecycle(market, V2, 1);
    }

    function testForkArbitrumV3() public {
        _fork("ARBITRUM_RPC_URL", "https://arb1.arbitrum.io/rpc");
        PoidhMarketplace market = new PoidhMarketplace([ARB_V1, V2, V3]);
        _lifecycle(market, V3, 1);
        _cancelCycle(market, V3, 2);
    }

    // ---------- Base: v2 + v3 ----------

    function testForkBaseV2() public {
        _fork("BASE_RPC_URL", "https://mainnet.base.org");
        PoidhMarketplace market = new PoidhMarketplace([V2, V3, address(0)]);
        _lifecycle(market, V2, 1);
    }

    function testForkBaseV3() public {
        _fork("BASE_RPC_URL", "https://mainnet.base.org");
        PoidhMarketplace market = new PoidhMarketplace([V2, V3, address(0)]);
        _lifecycle(market, V3, 292); // awarded claim held by an EOA (most v3 NFTs sit in poidh escrow)
        _cancelCycle(market, V3, 3784);
    }

    // ---------- Ethereum mainnet: v3 ----------

    function testForkEthereumV3() public {
        _fork("ETH_RPC_URL", "https://ethereum-rpc.publicnode.com");
        PoidhMarketplace market = new PoidhMarketplace([ETH_V3, address(0), address(0)]);
        _lifecycle(market, ETH_V3, 1);
        _cancelCycle(market, ETH_V3, 2);
    }
}
