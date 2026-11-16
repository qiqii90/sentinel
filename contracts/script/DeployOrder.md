# Deploy order (immutable callback sender — order is not optional)

1. **MockPriceFeed** on Base Sepolia
   `forge script script/DeployFeed.s.sol --rpc-url $BASE_SEPOLIA_RPC --broadcast`
   (or forge create). Record the feed address.
2. **SentinelReactive** on Lasna, constructor args: feed address,
   watched user, trigger price. Fund at deployment (`--value`) and/or
   `SYSTEM.depositTo(reactive)` afterwards for reserves.
3. **SentinelVault** on Base Sepolia, constructor args: callback proxy
   `0x476F44b11F5C942c58f4c8E3d0300E5710743585`, the SentinelReactive
   address from step 2, the feed address from step 1. Fund its callback
   reserves via proxy `depositTo(vault)` with Base Sepolia ETH.
4. **Wire up:** `setRecipient(vault)` and `setAiAgent(agent EOA)` on
   SentinelReactive.
5. **Sanity:** `debt() == 0` on both payers, Reactscan shows the reactive
   contract `active`, then run `demo/run-demo.sh`.

Scripts DeployFeed.s.sol / DeployReactive.s.sol / DeployVault.s.sol are
written in phase 2 alongside the final contract code.
