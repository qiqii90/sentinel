# Demo video script (must stay under 3:00)

Target runtime ~2:30. Record after two successful rehearsals.

| Time | Screen | Narration |
|---|---|---|
| 0:00–0:20 | README / diagram | "Sentinel is an AI guardian for leveraged positions, built on Reactive Omni for the Reactive Meets AI track." |
| 0:20–0:45 | Base Sepolia explorer: vault + open position | Show the open demo position and the protection trigger set on Lasna. |
| 0:45–1:05 | Terminal: `demo/run-demo.sh` sets the price below trigger | The origin event: `PriceUpdated` tx hash on Base Sepolia. |
| 1:05–1:35 | Lasna explorer + agent log | The reactive tx fires, `AiReviewRequested` is emitted, the agent's LLM prompt and JSON verdict appear in the log. Read the model's reason aloud. |
| 1:35–2:05 | Lasna verdict tx → Base Sepolia callback tx | `submitVerdict`, then the callback lands: `PositionClosedByGuardian`, collateral back with the user. |
| 2:05–2:30 | docs/loop-evidence.md | Show the four tx hashes in order — the full loop. Close on why a model beats a blind stop-loss: wick vs trend. |

Rules: real model run (AI_MODE=api), real testnet transactions, no
mocked screens. If a hop is slow on recording day, cut the waiting, not
the evidence.
