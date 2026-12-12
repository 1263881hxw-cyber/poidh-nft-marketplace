# Deployment runbook (do not deploy until ETH is funded and gas is cheap)

Measured 2026-12-12 (cast estimate against live RPCs, deployer
0xf896301f6569efb5a853c26be64c0dffa1bbe353):

| Network | Constructor collections | Deploy gas (units) |
|---|---|---|
| Arbitrum One (42161) | v1 0xdffe…b940, v2 0xddfb…7a80, v3 0x27e1…cf6a | 792,753 |
| Base (8453) | v2 0xddfb…7a80, v3 0x27e1…cf6a, 0x0 | 789,821 |
| Ethereum (1) | v3 0x9c5f…a4d9, 0x0, 0x0 | 789,579 |

Deployed bytecode: 3,247 bytes. At 2026-12-12 gas prices (ETH 0.057 gwei,
Base 0.006 gwei, Arbitrum 0.020 gwei) total deploy cost ≈ $0.10. Ethereum
mainnet is the volatile one: check gas before deploying there; above ~2 gwei
wait for a cheaper window (prize is 0.01111 ETH ≈ $16).

## Order of operations

1. Fund deployer wallet with ETH on all three networks
   (suggested: Ethereum 0.003, Arbitrum 0.001, Base 0.001).
2. Deploy on Base first (cheapest, smoke-test the flow), then Arbitrum,
   then Ethereum mainnet last when gas is cheap.
   - Preferred signing path: open `docs/deploy.html`, connect the
     deployer wallet in MetaMask, pick the network, click Deploy, confirm
     in MetaMask. Repeat per network. Record each contract address.
   - Alternative: `forge script script/Deploy.s.sol --rpc-url <RPC>
     --broadcast` with `PRIVATE_KEY` in the environment (never in chat).
3. Verify source on each explorer (free). Etherscan API v2 key works for
   Etherscan/Basescan/Arbiscan; Sourcify needs no key:
   ```bash
   # Ethereum
   forge verify-contract <ADDR> contracts/PoidhMarketplace.sol:PoidhMarketplace \
     --chain ethereum --etherscan-api-key $ETHERSCAN_API_KEY \
     --constructor-args $(cast abi-encode "constructor(address[3])" "[0x9c5F45D5e1382e4058D334d93C6c01442012a4D9,0x0000000000000000000000000000000000000000,0x0000000000000000000000000000000000000000]")
   # Base
   forge verify-contract <ADDR> contracts/PoidhMarketplace.sol:PoidhMarketplace \
     --chain base --etherscan-api-key $ETHERSCAN_API_KEY \
     --constructor-args $(cast abi-encode "constructor(address[3])" "[0xDdfb1A53E7b73Dba09f79FCA24765C593D447a80,0x27E117Cc9A8DA363442e7Bd0618939E3EEEACF6A,0x0000000000000000000000000000000000000000]")
   # Arbitrum
   forge verify-contract <ADDR> contracts/PoidhMarketplace.sol:PoidhMarketplace \
     --chain arbitrum --etherscan-api-key $ETHERSCAN_API_KEY \
     --constructor-args $(cast abi-encode "constructor(address[3])" "[0xdfFE8A4a4103f968Ffd61fd082D08c41dCf9b940,0xDdfb1A53E7b73Dba09f79FCA24765C593D447a80,0x27E117Cc9A8DA363442e7Bd0618939E3EEEACF6A]")
   ```
   Compiler settings must match foundry.toml: solc 0.8.24, optimizer on,
   200 runs. If no API key is available, use `--verifier sourcify` and also
   submit via each explorer's web UI (standard JSON input from
   `forge verify-contract --show-standard-json-input`).
4. Put the three deployed addresses into `docs/config.js`
   (MARKETPLACE_ADDRESSES), commit, push (GitHub Pages redeploys).
5. Smoke test on the live site: list a cheap owned NFT, buy it from a
   second wallet, withdraw proceeds; cancel another listing. Screenshot
   the marketplace page with a live listing visible.
6. Submit the poidh claim on Arbitrum bounty 165 with: screenshot, live
   site link, GitHub repo link, and the three verified contract links.
   Claim submission is a wallet-signed transaction by the account holder.
