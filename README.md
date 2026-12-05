# Sentinel — an AI guardian for leveraged positions

**Reactive Omni Buildathon · track: Reactive Meets AI · solo entry by @qiqii90**

A leveraged position on Base Sepolia is watched by a Reactive Contract on
Lasna. When the price crosses the user's protection trigger, the contract
does **not** act on a blind rule: it calls in an AI risk analyst. The model
reads the position snapshot, decides `CLOSE`, `HOLD`, or `CLOSE_PARTIAL`,
and only a confident `CLOSE` verdict makes the Reactive Contract fire a
callback that closes the position on Base Sepolia — before liquidation
would. The AI is part of the running system, in the decision path of every
trigger, exactly what this track asks for.

## The loop

```
Base Sepolia                      Lasna (Reactive)                 Off-chain
────────────                      ────────────────                 ─────────
MockPriceFeed.setPrice()
  └─ emits PriceUpdated ────────► SentinelReactive.react()
                                    price ≤ trigger?
                                    └─ emits AiReviewRequested ─► AI agent
                                                                      │ LLM call:
                                                                      │ position
                                                                      │ snapshot in,
                                                                      │ verdict JSON out
                                    submitVerdict(verdict) ◄────────┘
                                    verdict = CLOSE (confident)?
                                    └─ SYSTEM.requestCallbackV_1_0 ─► Base Sepolia
SentinelVault.emergencyClose() ◄──────────────────────────────────────┘
  └─ position closed, collateral returned,
     emits PositionClosedByGuardian
```

Every hop is an on-chain transaction, so the submission can show the full
loop with hashes: origin event tx → reactive tx → agent verdict tx →
callback tx. That is the buildathon's **Execution** criterion, satisfied
literally.

## Components

| Piece | Where | What it does |
|---|---|---|
| `MockPriceFeed` | Base Sepolia | Owner-settable price feed; emits `PriceUpdated(int256,uint256)`. Stands in for a real oracle in the demo. |
| `SentinelVault` | Base Sepolia | Demo leveraged-position vault (test ETH collateral). Callback contract: `emergencyClose()` is reachable only through the Reactive callback proxy, only for our reactive contract. |
| `SentinelReactive` | Lasna | The brain's on-chain half. Subscribes to `PriceUpdated`, holds the protection policy (watched user, trigger price), requests the AI review, validates the returned verdict (authorized agent, pending request, timestamp expiry), and requests the closing callback. |
| AI agent service | off-chain (TypeScript) | Watches Lasna for `AiReviewRequested`, builds the risk prompt, calls the LLM, parses the structured verdict, and submits it on Lasna. Deterministic `mock` mode exists for rehearsals; the real demo runs the real model. |

## Why this fits the judging criteria

- **Execution** — the full loop runs on public testnets with tx hashes at
  every hop; nothing is simulated end-to-end.
- **Integration** — Reactive does the watching, the state, the verdict
  validation, and the cross-chain execution. Remove it and the system does
  nothing. The AI is not decoration either: no confident AI verdict, no
  close (a hard price floor is kept only as a documented safety fallback).
- **Usefulness** — liquidation protection that can tell a flash wick from
  a real trend is a real problem for leveraged DeFi users; a fixed
  stop-loss cannot make that distinction.
- **Craft** — small, readable contracts; this README; a scripted,
  reproducible demo (`demo/`); a demo video under 3 minutes.

## Networks

- Origin + destination: **Base Sepolia** (chain 84532), callback proxy
  `0x476F44b11F5C942c58f4c8E3d0300E5710743585`
- Reactive: **Lasna testnet** (chain 5318007), system contract
  `0x8888888888888888888888888888888888888888`
- One faucet route funds everything: Base Sepolia ETH for deploys and
  callback reserves, and 0.1 ETH sent to the Reactive faucet contract on
  Base Sepolia returns 10 lREACT for Lasna. See `BUILD-PLAN.md`.

## Status

Phase 1 (research + design + scaffold) and phase 2 (contracts hardening:
pending-request dedup, ClosePartial path, hard-floor fallback, full forge
test suite — 35 tests passing, including end-to-end loop tests against a
mocked system contract) done 2026-11-17. Phase 4 (AI agent) done
2026-12-05: the TypeScript agent watches Lasna, enriches each request
from the vault, calls a real LLM (gpt-oss-20b via Pollinations,
OpenAI-compatible endpoint, key from env only) and submits the verdict
on-chain; the verdict path was verified live against the model API.
Phase 3 (funding + deployment) is scripted end-to-end in `deploy.sh`
and phase 5's demo driver is `demo/run-demo.sh`; both run as soon as the
dedicated testnet wallet holds Base Sepolia faucet ETH. See
`BUILD-PLAN.md` for phases and deadlines. Research notes and sources:
`RESEARCH.md`.

## Layout

```
contracts/   Foundry project (solc 0.8.29, reactive-lib-omni)
  src/origin/     MockPriceFeed, SentinelVault      (Base Sepolia)
  src/reactive/   SentinelReactive                  (Lasna)
  script/         deploy scripts, in dependency order
  test/           unit tests (incl. react() driven by a mock system call)
agent/       TypeScript AI agent service (viem + LLM client)
demo/        scripted end-to-end demo + recording checklist
docs/        submission assets (addresses, tx hashes, video script)
```
