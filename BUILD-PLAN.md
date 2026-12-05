# Build plan — Sentinel (Reactive Meets AI)

**Hard deadline: submission 2026-12-06 03:00 WIB.**
**Internal code freeze: 2026-12-04** (only demo + submission work after).
Today: 2026-11-17. The build is small on purpose; the buffer is for the
two things that actually kill hackathon entries — funding friction and
demo-day surprises.

## Phase 1 — Research, design, scaffold · 17 Nov · DONE

- [x] Event rules, tracks, judging criteria, submission requirements
      confirmed from the official announcement (see `RESEARCH.md`).
- [x] Omni developer model confirmed from dev.reactive.network (system
      contract, subscribe/react/callback APIs, payment model, proxies).
- [x] Design fixed: Sentinel (this repo's README).
- [x] Repo scaffolded: contracts + agent skeletons, Foundry config,
      dedicated testnet wallet generated.
- [x] `reactive-lib-omni` v0.1.0 installed and **`forge build` is green**
      (solc 0.8.29, zero errors) — the skeleton contracts already compile
      with the full loop wired; phase 2 is tests + hardening, not a
      from-scratch implementation.
- [x] Dedicated testnet wallet: `0x849EaDA6932219b4F885c510c35C16501861916D`
      (key in `testnet-wallet.json`, mode 600, gitignored — testnet only).

## Phase 2 — Contracts · 18–24 Nov

- [x] `forge install Reactive-Network/reactive-lib-omni` + remapping
      done in phase 1; `forge build` green. Pending-request dedup and
      ClosePartial/hard-floor paths in `SentinelReactive` implemented
      2026-11-17 (early; phase 2 window was 18–24 Nov).
- [x] Implement `MockPriceFeed` + `SentinelVault` (Base Sepolia side),
      unit tests incl. callback auth (both modifiers) and a forged-caller
      rejection test.
- [x] Implement `SentinelReactive` (Lasna side): subscription, policy,
      review request, verdict intake with timestamp expiry, callback
      request, `coverDebt()` exposure.
- [x] Local test that drives `react()` with a fabricated `LogRecord`
      through a mock system caller, asserting the callback request path.
      Full suite: 35 forge tests, all passing (feed 3, vault 9,
      reactive + full loop 23) — incl. end-to-end loop tests that take
      the recorded callback payload, deliver it through the mock proxy,
      and assert the vault payout. Design choices made in phase 2:
      hard floor = owner-set `hardFloorPrice` below the trigger (0 =
      disabled); at/below it react() closes immediately with reasonCode
      2, resolving any pending request. ClosePartial share =
      owner-set `partialBps` (default 5000), reasonCode 3, delivered to
      the new `SentinelVault.emergencyClosePartial`.

## Phase 3 — Funding + deployment · 25–27 Nov

Funding route (one currency: Base Sepolia ETH → everything):

1. Get Base Sepolia ETH into the dedicated wallet (public faucet; if all
   public routes fail, escalate to parent early — Kiki may need to claim
   on his phone).
2. Swap for lREACT: `cast send 0x2afaFD298b23b62760711756088F75B7409f5967
   --value 0.1ether "request(address)" 0x849EaDA6932219b4F885c510c35C16501861916D`
   on Base Sepolia → 10 lREACT on Lasna.
3. Deploy order (immutable callback sender makes order matter):
   a. `SentinelReactive` on Lasna (needs feed address on Base Sepolia —
      deploy `MockPriceFeed` first, or pass its address once known).
   b. `MockPriceFeed` + `SentinelVault` on Base Sepolia, vault constructed
      with proxy `0x476F44b11F5C942c58f4c8E3d0300E5710743585` and the
      reactive contract's address.
   c. `setRecipient(vault)` + `setAiAgent(agent EOA)` on the reactive
      contract.
   d. Fund: `SYSTEM.depositTo(reactive)` on Lasna (reserves);
      proxy `depositTo(vault)` on Base Sepolia (callback reserves);
      confirm `debt() == 0` and status active on both sides.
4. Verify contracts on Sourcify (`forge verify-contract --verifier
   sourcify --chain-id 5318007` / Base Sepolia equivalent).

## Phase 4 — AI agent · 28 Nov – 1 Dec — DONE 2026-12-05 (sprint)

- [x] Agent watches Lasna `AiReviewRequested` (viem `watchContractEvent`),
      plus a Base Sepolia watcher that appends the callback hop.
- [x] Prompt builder: position snapshot (price vs trigger, size,
      collateral ratio, recent move %) → strict JSON verdict
      `{verdict, confidence, reason}`.
- [x] LLM call via API key **from env only** (`LLM_API_KEY`); `AI_MODE=mock`
      deterministic fallback for rehearsals, never for the recorded demo.
      Live route: Pollinations (gpt-oss-20b, OpenAI-compatible), key
      injected as a connector surrogate by `agent/run_agent.py` — the
      real key never touches disk. Verified live 2026-12-05: the demo
      snapshot returns a real Close @84 verdict with a written reason.
- [x] `submitVerdict` tx on Lasna; logging of every request/verdict with
      tx hashes into `docs/loop-evidence.md`.
- [ ] Rehearse the full loop end-to-end at least twice; record the hashes.
      (Blocked on phase 3 funding — see below.)

## Phase 5 — Demo + submission pack · 2–4 Dec (freeze 4 Dec)

- [x] `demo/run-demo.sh`: scripted price crash → AI verdict → position
      closed; prints every tx hash in order.
- [ ] Demo video **< 3 minutes** per `demo/VIDEO-SCRIPT.md`.
      (Needs the funded live loop first.)
- [x] `docs/SUBMISSION.md`: one-paragraph pitch filled; addresses and
      loop tx hashes land when phases 3–4 run live.
- [ ] Make the GitHub repo public (parent/Kiki step) and final README pass.

## Sprint note — 2026-12-05

Phase 3 turned out to be the only hard blocker: the dedicated wallet
holds 0 Base Sepolia ETH and every headless faucet route is gated
(pk910 PoW faucet: captcha required to start + CryptoNight PoW;
Alchemy/QuickNode/CDP: account-gated; Bware faucet endpoint down).
`deploy.sh` (repo root) now automates ALL of phase 3 — faucet swap,
deploy order, wiring, reserve top-ups, debt checks, agent/.env +
docs/deployment.txt — and aborts with the faucet instructions when the
balance is short. Once the wallet holds ≥ 0.12 Base Sepolia ETH
(owner claim, ~1 minute on a phone via the Google Cloud Web3 faucet),
the remaining sequence is: `./deploy.sh` → start agent
(`cd agent && python3 run_agent.py`) → `./demo/run-demo.sh` twice →
record the video → fill `docs/SUBMISSION.md` → submit.

## Phase 6 — Submit · 5 Dec

- [ ] Parent submits on DoraHacks (account @qiqii90, track
      "Reactive Meets AI") **before** 2026-12-06 03:00 WIB. Target:
      submit on 5 Dec, not deadline night.

## Toolchain setup notes

- Foundry 1.9.0 already installed in this VM (`~/.foundry/bin`); Node 24.
- `contracts/foundry.toml` pins solc 0.8.29 (Omni target) and the
  `@reactive/` remapping.
- Keys: only ever from `testnet-wallet.json` (dedicated, testnet-only) or
  env vars. Nothing real, nothing committed: `.gitignore` covers
  `testnet-wallet.json`, `.env`, `broadcast/` receipts stay local except
  the addresses/hashes copied into `docs/`.
- All timers use **timestamps**, per the Base Sepolia 200 ms block warning
  in the official rules.
