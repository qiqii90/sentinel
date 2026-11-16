/**
 * Sentinel AI agent — the off-chain half of the guardian.
 *
 * Loop:
 *   1. Watch SentinelReactive on Lasna for AiReviewRequested.
 *   2. Enrich: read the position from SentinelVault on Base Sepolia
 *      (the reactive contract cannot read origin-chain state; we can).
 *   3. Ask the LLM for a verdict (src/llm.ts).
 *   4. Submit the verdict on Lasna via submitVerdict(); a confident CLOSE
 *      makes the reactive contract fire the closing callback itself.
 *   5. Log every hop with tx hashes to ../docs/loop-evidence.md —
 *      that log is the Execution evidence for the submission.
 *
 * Phase 4 wires the viem clients and event watcher; the control flow
 * below is the real shape, with TODO markers at the chain calls.
 */
import { keccak256, toBytes } from "viem";
import { buildPrompt, decide, verdictToEnum, type PositionSnapshot } from "./llm.js";

const reactiveAbi = [
  {
    type: "event",
    name: "AiReviewRequested",
    inputs: [
      { name: "requestId", type: "uint256", indexed: true },
      { name: "user", type: "address", indexed: true },
      { name: "price", type: "int256" },
      { name: "triggerPrice", type: "int256" },
    ],
  },
  {
    type: "function",
    name: "submitVerdict",
    stateMutability: "nonpayable",
    inputs: [
      { name: "requestId_", type: "uint256" },
      { name: "verdict_", type: "uint8" },
      { name: "confidence_", type: "uint8" },
      { name: "reasonHash_", type: "bytes32" },
    ],
    outputs: [],
  },
] as const;

async function handleReviewRequest(requestId: bigint, snapshot: PositionSnapshot) {
  const verdict = await decide(snapshot);
  const reasonHash = keccak256(toBytes(verdict.reason));
  console.log(
    `[sentinel] request ${requestId}: ${verdict.verdict} @${verdict.confidence} — ${verdict.reason}`,
  );
  console.log(`[sentinel] prompt was:\n${buildPrompt(snapshot)}`);
  // TODO(phase-4): walletClient.writeContract({
  //   address: REACTIVE_ADDR, abi: reactiveAbi, functionName: "submitVerdict",
  //   args: [requestId, verdictToEnum(verdict.verdict), verdict.confidence, reasonHash],
  // }) and append the tx hash + full reason to docs/loop-evidence.md.
  void verdictToEnum;
  void reasonHash;
}

async function main() {
  // TODO(phase-4): create public/wallet clients for Lasna + Base Sepolia,
  // load the agent key from WALLET_FILE, then:
  //   lasnaClient.watchContractEvent({ address: REACTIVE_ADDR, abi: reactiveAbi,
  //     eventName: "AiReviewRequested", onLogs: ... })
  // where each log is enriched from the vault before handleReviewRequest().
  console.log("[sentinel] skeleton — watcher lands in phase 4");
  void handleReviewRequest;
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
