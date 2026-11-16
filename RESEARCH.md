# Reactive Omni Buildathon — Research (Phase 1)

Researched 2026-11-17. All facts below are from the official Reactive blog and the
official developer docs at dev.reactive.network, crawled live today.

## 1. The event

- **Name:** Reactive Omni Buildathon (Reactive Network), run through DoraHacks.
- **Window:** 5 Nov 2026 – 5 Dec 2026 (blog). Kiki's registration states the
  submission deadline as **2026-12-06 03:00 WIB** (= 5 Dec 20:00 UTC), solo,
  account @qiqii90, track **"Reactive Meets AI"**.
- **Prize pool:** $5,500 total, denominated in USD, **paid in REACT**.
  - Every Second Counts: $2,000 first / $250 runner-up
  - Set It and Forget It: $2,000 first / $250 runner-up
  - **Reactive Meets AI: $1,000, first place only** (no runner-up prize listed)
- **Judges:** the Reactive team (guest judges, if any, announced on DoraHacks).

## 2. The three tracks

1. **Every Second Counts** — latency-critical DeFi on Unichain Sepolia and/or
   Base Sepolia with Lasna in the middle. Must run on Lasna testnet.
2. **Set It and Forget It** — personal automations, any supported chain,
   mainnet or Lasna. Usefulness over speed.
3. **Reactive Meets AI** (our track) — deliberately open. "Bring a neural
   network into the loop": a model may decide what a reactive contract does
   next, interpret the events it picks up, or be triggered by them.
   **Hard rule: the AI must be part of the running system, not just the tool
   used to write the code.** Projects where AI only helped build belong in
   Set It and Forget It. This track may use Reactive mainnet **or Lasna**.

## 3. What must be submitted (per the official announcement)

- Link to a **public, open-source repository**.
- **Deployed contract addresses.**
- **A few transaction hashes showing the full loop** from origin event to
  callback.
- **Demo video under 3 minutes.**
- Everything must be **built during the event**; prior work may only come in
  as a dependency, not as the submission itself.

## 4. Judging criteria (each scored 1–5, equally weighted)

- **Execution** — does it run? Judges want to see the reactive transactions
  and the callbacks they trigger, on-chain. **Entries without them are not
  scored further.** This is the gate criterion: a live, demonstrable loop is
  mandatory, slides alone score zero.
- **Integration** — does the reactive contract do real work, or is it bolted on?
- **Usefulness** — does it solve a problem real users have?
- **Craft** — readable code, a working demo, documentation someone else
  could follow.

## 5. Ground rules worth designing around

- Reactive Meets AI may run on **Lasna testnet** → no real funds needed.
- On **Base Sepolia**, blocks arrive every ~200 ms since the Denim upgrade:
  use **timestamps, not block counts**, for timers/cooldowns/deadlines.
- Repositories must be public by submission time.

## 6. Reactive Omni — how it works (developer docs)

Reactive Omni is the new version of Reactive Network (mainnet live since
28 Oct 2026): CometBFT consensus, **~1 s blocks, instant finality**, full EVM
compatibility, Solidity **0.8.29**. The old ReactVM dual-deployment model is
gone: a reactive contract is now an ordinary contract on one network.

### Core model

- A **Reactive Contract** inherits `AbstractReactive`, subscribes to event
  logs via the **system contract**, and implements `react(LogRecord)`.
- **System contract (mainnet + Lasna): `0x8888888888888888888888888888888888888888`**
- Subscribe in the constructor (or any time):
  `SYSTEM.subscribe(chainId, contract, topic0, topic1, topic2, topic3)` —
  any topic can be the wildcard `REACTIVE_IGNORE`
  (`0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad`);
  matching is equality-only; at least one criterion must be specific.
- When a matching log appears, the system contract calls
  `react(LogRecord memory log_) external onlySystem`. `LogRecord` carries
  chainId, contractAddress, topics 0–3, `data` (ABI-encoded non-indexed
  params), blockNumber, opCode (topic count), blockHash, txHash, logIndex.
  Never revert as a filter — a reverting `react()` is still billed.
- **Callbacks:** `SYSTEM.requestCallbackV_1_0(CallbackConfiguration_V_1_0{
  chainId, recipient, gasLimit, payload })`. The network replaces the first
  160 bits of the payload with the requesting reactive contract's address,
  so the payload's first argument must be declared `address` and passed as
  `address(0)`. Minimum callback gas limit: 100,000. Reactive tx gas cap:
  900,000.
- **Callback contracts** (destination chain) inherit `AbstractCallback(
  callbackProxy, callbackSender)` — both immutable. Guard callback methods
  with **both** `onlyServiceProvider` (caller is the proxy) and
  `onlyCallbackSender(firstArg)` (injected address is our reactive
  contract). Deployment order: (1) reactive contract, (2) callback contract
  with the reactive address, (3) owner-only setter on the reactive contract
  to record the recipient, (4) fund both. A wrong `callbackSender_` is
  unrecoverable — redeploy.
- **CRON subscriptions** exist (legacy system contract
  `0x0000000000000000000000000000000000fffFfF` emits Cron1/10/100/1000/10000);
  every tick bills whether or not `react()` acts. Not needed for our design;
  noted for the optional timeout fallback.

### Money model (testnet values, but the mechanics matter for the demo)

- Reactive contracts **pay for their own reactive transactions** in REACT
  (lREACT on Lasna). Fund via payable constructor, direct transfer +
  inherited `pay()`, or `SYSTEM.depositTo(contract)` to credit reserves.
- **Any outstanding debt stops execution entirely** (`debt(address)` /
  `reserves(address)` readable via cast). Failed executions are still
  charged in full.
- **Callback contracts pay for callbacks in the destination chain's native
  token** (Base Sepolia ETH in our case), billed by the callback proxy.
  Fund via proxy `depositTo(callbackContract)` or direct transfer +
  `coverDebt()`.

### Networks and addresses

| Network | Chain ID | RPC | Explorer | Currency |
|---|---|---|---|---|
| Reactive Lasna (testnet) | 5318007 | https://lasna-rpc.rnk.dev/ | https://lasna.reactscan.net | lREACT |
| Reactive Mainnet | 1597 | https://mainnet-rpc.rnk.dev/ | https://reactscan.net | REACT |
| Base Sepolia | 84532 | public RPCs | https://sepolia.basescan.org | ETH (test) |
| Ethereum Sepolia | 11155111 | public RPCs | https://sepolia.etherscan.io | ETH (test) |
| Unichain Sepolia | 1301 | public RPCs | https://sepolia.uniscan.xyz | ETH (test) |

Callback proxies (testnet): **Base Sepolia
`0x476F44b11F5C942c58f4c8E3d0300E5710743585`**, Ethereum Sepolia
`0xAa14d9Cd0f788Ca23d11805986C1d8bd035D23b4`, Unichain Sepolia
`0x775c9B990ADe401060B78D0e98684eEf8d2466C1`, Lasna = system contract
`0x8888888888888888888888888888888888888888`.

### Faucet (how lREACT is obtained)

There is no plain web faucet drip: **send Sepolia ETH to a faucet contract,
get lREACT at 1 ETH → 100 lREACT** (max 5 ETH per tx):
- Ethereum Sepolia faucet contract: `0x9b9BB25f1A81078C544C829c5EB7822d747Cf434`
- Base Sepolia faucet contract: `0x2afaFD298b23b62760711756088F75B7409f5967`
- Or call `request(address)` on either with value attached, e.g.
  `cast send 0x2afa...5967 --value 0.1ether "request(address)" $WALLET`.

**Consequence:** one testnet currency — Base Sepolia ETH — funds everything
in our design: origin deploys, callback reserves, and 0.1 ETH → 10 lREACT
for Lasna deploys + reactive-contract reserves.

### Tooling

- Library: **github.com/Reactive-Network/reactive-lib-omni** (Foundry
  submodule; imports are `@reactive/src/...`, remap
  `@reactive/=lib/reactive-lib-omni/`). Provides `AbstractReactive`,
  `AbstractCallback`, `AbstractPayer`, `ISystemContract`, `IReactive`.
- Foundry `cast`/`forge` work out of the box; contract verification via
  Sourcify (`forge verify-contract --verifier sourcify --chain-id 5318007`).
- Local toolchain present in this VM: forge/cast 1.9.0, Node 24, git.

## 7. Open questions (for phase 2 / parent)

1. **DoraHacks submission-form specifics** — the public rules live in the
   official blog post; the exact BUIDL form fields on the DoraHacks
   hackathon page (e.g. mandatory video host, tags, prize wallet field)
   could not be pulled from search results and should be confirmed by the
   parent at submission time (Kiki is already registered; no login in
   phase 1 per instructions).
2. **Base Sepolia ETH source** — the dedicated wallet needs test ETH.
   Public faucets vary (some need a mainnet balance or an account). If all
   public routes fail, Kiki may need to claim from a faucet on his phone —
   flag early in phase 2, do not let it block contract development.
3. **LLM API access for the agent** — the agent service needs an LLM API
   key at run time (Anthropic or OpenAI; the event tags list both). The key
   must come from env at run time, never be committed. If no key is
   available for the live demo, the agent has a deterministic `mock` mode
   for rehearsals, but the recorded demo should run the real model — the
   track's one rule is that the AI is genuinely in the loop.
4. **Prize-claim wallet** — prizes are paid in REACT; which address Kiki
   wants on the submission is his call at submission time (not needed for
   building).

## Sources

- Official announcement + rules + tracks + judging:
  https://blog.reactive.network/reactive-omni-buildathon-thirty-days-to-find-out-what-one-second-buys/
- Docs home / Omni migration notes: https://dev.reactive.network/
- Reactive contracts guide: https://dev.reactive.network/reactive-contracts
- Callback contracts guide: https://dev.reactive.network/callback-contracts
- Economy & system interactions: https://dev.reactive.network/economy
- Networks (Lasna/mainnet params, faucet): https://dev.reactive.network/reactive-mainnet
- Origins & destinations (callback proxies): https://dev.reactive.network/origins-and-destinations
- Library source: https://github.com/Reactive-Network/reactive-lib-omni
- Omni architecture roadmap: https://blog.reactive.network/reactive-network-roadmap-a-closer-look-at-the-technical-details/
