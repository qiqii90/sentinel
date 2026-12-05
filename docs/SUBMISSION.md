# DoraHacks submission pack — Sentinel (fill in phase 5)

- **Track:** Reactive Meets AI
- **Public repo:** https://github.com/qiqii90/sentinel
- **Demo video (< 3 min):** https://muse.ai/files/1372303235974680/1144129845044021/koydilwkfz11xex610j7fsqn/sentinel-demo.mp4 (91s; file also in repo at demo/sentinel-demo.mp4)

## Deployed contracts

| Contract | Network | Address | Explorer |
|---|---|---|---|
| MockPriceFeed | Base Sepolia (84532) | 0x86C95A0C2f376B3B1804f108B4382f509F6Cc4bE | https://sepolia.basescan.org/address/0x86C95A0C2f376B3B1804f108B4382f509F6Cc4bE |
| SentinelVault | Base Sepolia (84532) | 0xC1f77d77B2c68FE4F376bAF10aa3F8DCd450c389 | https://sepolia.basescan.org/address/0xC1f77d77B2c68FE4F376bAF10aa3F8DCd450c389 |
| SentinelReactive | Lasna (5318007) | 0xB2babfe24223e04B7E28D64D3A96c5795EFaFDb8 | |

## Full-loop evidence (one guardian close, in order)

1. Origin event tx (PriceUpdated 2480 on Base Sepolia): 0x902dbcb735d34c44190252f3bc323d6beb7a0e54f6a2b7ceca8fb6724ab0b656
2. Reactive tx (AiReviewRequested #5 on Lasna): 0x21b8c982eb48fc6dcd62b30567941f80a35a5beb276ef9172b40682b4febd057
3. Verdict tx (submitVerdict on Lasna): 0xee271c025b93abe7e10b9a4940ea86e9207eba7be499778ec0fa8905f7a394bf
4. Callback tx (PositionClosedByGuardian on Base Sepolia): 0xcfaf6d8fbd083157bbafffeaedac0b1b95d69ea0d5945be34712bf0b5bd3242c

Full log: `docs/loop-evidence.md`.

## Pitch (one paragraph)

Sentinel is an AI guardian for leveraged positions. A Reactive Contract
on Lasna watches a demo position vault on Base Sepolia; when the price
crosses the user's protection trigger, the contract does not act on a
blind rule — it opens an AI review. An off-chain agent reads the
position snapshot (entry, current price, collateral, recent move), asks
an LLM risk analyst for a structured verdict (CLOSE, HOLD, or
CLOSE_PARTIAL, with confidence and a written reason), and submits that
verdict on-chain. Only a confident CLOSE makes the reactive contract
fire the callback that closes the position on Base Sepolia — before
liquidation would. The AI is part of the running system, in the
decision path of every trigger, and every hop of the loop is a public
testnet transaction with a hash in `docs/loop-evidence.md`. A hard
price floor remains as a documented safety fallback for the case where
no verdict ever arrives.
