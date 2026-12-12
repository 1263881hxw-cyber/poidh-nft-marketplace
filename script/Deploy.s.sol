// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {PoidhMarketplace} from "../contracts/PoidhMarketplace.sol";

/// @notice Minimal cheatcode interface for scripts (no forge-std dependency).
interface ScriptVm {
    function envUint(string calldata name) external returns (uint256);
    function startBroadcast(uint256 privateKey) external;
    function stopBroadcast() external;
}

/// @notice Deploys PoidhMarketplace with the correct immutable collection set
///         for the target chain, chosen by chain id:
///           Arbitrum One (42161): poidh v1 + v2 + v3
///           Base (8453):          poidh v2 + v3
///           Ethereum (1):         poidh v3
///
///         Usage (deployer signs; never paste a private key into chat/logs):
///           PRIVATE_KEY=0x... forge script script/Deploy.s.sol \
///             --rpc-url <RPC> --broadcast
///
///         A MetaMask-based alternative that needs no private key handling is
///         frontend/deploy.html (open it, connect the deployer wallet, deploy
///         once per network).
contract Deploy {
    ScriptVm internal constant vm = ScriptVm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    address internal constant ARB_V1 = 0xdfFE8A4a4103f968Ffd61fd082D08c41dCf9b940;
    address internal constant V2 = 0xDdfb1A53E7b73Dba09f79FCA24765C593D447a80; // Arbitrum + Base
    address internal constant V3 = 0x27E117Cc9A8DA363442e7Bd0618939E3EEEACF6A; // Arbitrum + Base
    address internal constant ETH_V3 = 0x9c5F45D5e1382e4058D334d93C6c01442012a4D9;

    function collectionsForChain(uint256 chainId) public pure returns (address[3] memory) {
        if (chainId == 42161) return [ARB_V1, V2, V3]; // Arbitrum One
        if (chainId == 8453) return [V2, V3, address(0)]; // Base
        if (chainId == 1) return [ETH_V3, address(0), address(0)]; // Ethereum mainnet
        revert("unsupported chain");
    }

    function run() external returns (PoidhMarketplace market) {
        address[3] memory cols = collectionsForChain(block.chainid);
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        market = new PoidhMarketplace(cols);
        vm.stopBroadcast();
    }
}
