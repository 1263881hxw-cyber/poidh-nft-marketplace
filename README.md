# poidh NFT Marketplace

A simple, immutable, permissionless NFT marketplace for [poidh](https://poidh.xyz)
NFTs, built for poidh Arbitrum bounty #165 ("Build an open source poidh NFT
marketplace"). MIT licensed — contracts, deployment scripts, tests, ABI and
frontend.

## Supported collections (six)

| Network | Version | Collection |
|---|---|---|
| Arbitrum | v1 | `0xdffe8a4a4103f968ffd61fd082d08c41dcf9b940` |
| Arbitrum | v2 | `0xddfb1a53e7b73dba09f79fca24765c593d447a80` |
| Arbitrum | v3 | `0x27e117cc9a8da363442e7bd0618939e3eeeacf6a` |
| Base | v2 | `0xddfb1a53e7b73dba09f79fca24765c593d447a80` |
| Base | v3 | `0x27e117cc9a8da363442e7bd0618939e3eeeacf6a` |
| Ethereum | v3 | `0x9c5f45d5e1382e4058d334d93c6c01442012a4d9` |

One `PoidhMarketplace` contract is deployed per network (Arbitrum, Base,
Ethereum mainnet), each supporting that network's collections above.

## Contract design (`contracts/PoidhMarketplace.sol`)

- **Immutable & permissionless.** Supported collections are `immutable`
  constructor arguments. No owner, no admin functions, no pause, no
  upgradeable proxy, no centralized dependency. Nobody — including the
  deployer — can seize escrowed NFTs or withdraw another user's funds.
- **Escrow listings.** `list(collection, tokenId, price)` moves the NFT into
  the contract; it leaves only via `cancel` (back to seller) or `buy` (to
  buyer).
- **Pull payments (mandatory).** Sale proceeds and royalties accrue in
  `pendingWithdrawals` and are claimed with `withdraw()`. No ETH is sent
  during a purchase.
- **No marketplace fee.** ERC2981 royalties are respected where supported
  (poidh v1/v2 charge 5%; v3 does not implement ERC2981, verified on-chain).
  Royalty reads are defensive: a reverting, zero-receiver or over-price
  royalty is treated as zero rather than blocking or corrupting a sale.
- **Exact-price buys** (`msg.value == price`), plain `transferFrom` (no
  receiver hooks), checks-effects-interactions ordering, and a reentrancy
  guard on every state-changing function.
- **Permissionless frontends.** Listings are fully reconstructible from
  `Listed` / `Cancelled` / `Purchased` events plus the public `listings`
  mapping — any third party can build an independent frontend over the same
  listings with no backend or indexer.

Known inherent limitations: NFTs sent directly to the contract outside
`list` cannot be recovered (deliberately no admin rescue); force-sent ETH
(selfdestruct/coinbase) is not credited to anyone; a seller/royalty receiver
contract that rejects ETH cannot withdraw until it can receive ETH (other
users unaffected).

## Frontend (`docs/`)

Static, mobile-friendly single page (`index.html` + `config.js`, ethers v6):
browse active listings across all three networks on one page with network /
poidh version badges and original NFT imagery/metadata, connect a wallet,
list your poidh NFT (approve + escrow), buy, cancel, and view/withdraw ETH
proceeds per network. `deploy.html` deploys the contract from a browser
wallet (no private-key handling).

## Tests

```bash
forge test --match-contract PoidhMarketplaceTest   # 31 unit tests (mocks, reentrancy, hostile royalties)
forge test --match-contract ForkTest               # fork tests vs all six live collections
```

Fork tests fork Arbitrum/Base/Ethereum via public RPCs (override with
`ARBITRUM_RPC_URL` / `BASE_RPC_URL` / `ETH_RPC_URL`), deploy the marketplace
with production configuration, and run list → buy → withdraw (plus cancel)
using real tokens and their real owners. No forge-std dependency: tests use a
minimal cheatcode interface (`test/Vm.sol`), so the repo builds with only
solc 0.8.24.

## Deployment

See [DEPLOY.md](DEPLOY.md). Deployed addresses:

| Network | Marketplace | Verified source |
|---|---|---|
| Arbitrum | _pending deployment_ | |
| Base | _pending deployment_ | |
| Ethereum | _pending deployment_ | |

Live app: https://1263881hxw-cyber.github.io/poidh-nft-marketplace/ (contracts pending deployment)

## License

MIT — see [LICENSE](LICENSE).
