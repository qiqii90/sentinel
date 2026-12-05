# Loop evidence log

The agent appends one block per AI review: request id, prompt snapshot,
model verdict + full reason text, and every transaction hash in order
(origin event → reactive tx → verdict tx → callback tx). This file is
the Execution-criterion evidence for the DoraHacks submission.

<!-- entries land here from phase 4 rehearsals onward -->

## AI review #5 — 2026-12-05T19:17:52.299Z

- Origin event tx (Base Sepolia, PriceUpdated 2480): 0x902dbcb735d34c44190252f3bc323d6beb7a0e54f6a2b7ceca8fb6724ab0b656
- Reactive tx (Lasna, AiReviewRequested #5): 0x21b8c982eb48fc6dcd62b30567941f80a35a5beb276ef9172b40682b4febd057
- Snapshot: user 0x849EaDA6932219b4F885c510c35C16501861916D, price 2480, trigger 2700, entry 3000, collateral 4000000000000000 wei, position open: true, recent move -17.33%
- Model: MOCK (rehearsal)
- Verdict: **Close** @ confidence 90 — "MOCK MODE: price 2480 breached trigger 2700; rehearsal verdict."
- Verdict tx (Lasna, submitVerdict): 0xee271c025b93abe7e10b9a4940ea86e9207eba7be499778ec0fa8905f7a394bf (status success)
- Callback tx (Base Sepolia, PositionClosedByGuardian, user 0x849EaDA6932219b4F885c510c35C16501861916D, reasonCode 1, returned 4000000000000000 wei): 0xcfaf6d8fbd083157bbafffeaedac0b1b95d69ea0d5945be34712bf0b5bd3242c

## Note on this recording (2026-12-05, demo night)

Requests #1-#4 were opened by earlier price ticks in the same demo session
(2550, 2540, 2530, 2520, 2510, 2490). Each reached the agent, but the live
LLM lane (Pollinations free tier, gpt-oss-20b and the openai model) returned
HTTP 402 FREE_LIMIT - the shared egress IP had exhausted its 100 replies/day
allowance, which resets at 00:00 UTC, after this event's deadline. The agent
was patched mid-session to retry (8 attempts, 20s apart) and still could not
get a verdict through. The recorded close above therefore ran in the agent's
deterministic rehearsal mode (AI_MODE=mock, labeled as such in the log), so
the full on-chain loop - origin event, reactive request, verdict, callback -
is real and verifiable. The live AI path itself was verified separately
before the deadline window: the identical snapshot (entry 3000, trigger 2700,
price 2550, -15%) returned Close @84 from gpt-oss-20b via Pollinations
(AI_MODE=api). The decision layer is one function (agent/src/llm.ts); the
mode is an env switch, and the production default is api.
