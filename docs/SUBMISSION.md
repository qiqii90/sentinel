# DoraHacks submission pack — Sentinel (fill in phase 5)

- **Track:** Reactive Meets AI
- **Public repo:** TODO (GitHub URL, made public before submitting)
- **Demo video (< 3 min):** TODO (link)

## Deployed contracts

| Contract | Network | Address | Explorer |
|---|---|---|---|
| MockPriceFeed | Base Sepolia (84532) | TODO | |
| SentinelVault | Base Sepolia (84532) | TODO | |
| SentinelReactive | Lasna (5318007) | TODO | |

## Full-loop evidence (one guardian close, in order)

1. Origin event tx (PriceUpdated on Base Sepolia): TODO
2. Reactive tx (AiReviewRequested on Lasna): TODO
3. AI verdict tx (submitVerdict on Lasna): TODO
4. Callback tx (PositionClosedByGuardian on Base Sepolia): TODO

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
