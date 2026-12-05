/**
 * Sentinel AI agent — the off-chain half of the guardian.
 *
 * Loop:
 *   1. Watch SentinelReactive on Lasna for AiReviewRequested.
 *   2. Enrich: read the position from SentinelVault on Base Sepolia
 *      (the reactive contract cannot read origin-chain state; we can).
 *   3. Ask the LLM for a verdict (src/llm.ts) — AI_MODE=api is the live
 *      mode; the model is genuinely in the decision path.
 *   4. Submit the verdict on Lasna via submitVerdict(); a confident CLOSE
 *      makes the reactive contract fire the closing callback itself.
 *   5. Log every hop with tx hashes to ../docs/loop-evidence.md —
 *      that log is the Execution evidence for the submission. A second
 *      watcher on Base Sepolia appends the callback line when the
 *      guardian close lands.
 *
 * Config comes from agent/.env (see .env.example). The wallet key is
 * loaded from WALLET_FILE (the dedicated testnet wallet JSON) and never
 * logged. LLM_API_KEY arrives via the environment (see run_agent.py).
 */
import {
  createPublicClient,
  createWalletClient,
  defineChain,
  http,
  keccak256,
  toBytes,
  type Address,
  type Hex,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { baseSepolia } from "viem/chains";
import { appendFileSync, existsSync, readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  buildPrompt,
  decide,
  verdictToEnum,
  type PositionSnapshot,
} from "./llm.js";

const AGENT_DIR = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const REPO_DIR = resolve(AGENT_DIR, "..");
const EVIDENCE_FILE = resolve(REPO_DIR, "docs/loop-evidence.md");
const ORIGIN_FILE = resolve(REPO_DIR, "demo/last-origin.json");

// ---- tiny .env loader (no dependency) -----------------------------------
function loadEnvFile(path: string) {
  if (!existsSync(path)) return;
  for (const line of readFileSync(path, "utf8").split("\n")) {
    const m = line.match(/^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)\s*$/);
    if (m && process.env[m[1]] === undefined) {
      process.env[m[1]] = m[2].replace(/^["']|["']$/g, "");
    }
  }
}
loadEnvFile(resolve(AGENT_DIR, ".env"));

function required(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`Missing required env ${name} (see agent/.env.example)`);
  return v;
}

// ---- config --------------------------------------------------------------
const LASNA_RPC = required("LASNA_RPC");
const BASE_RPC = process.env.BASE_SEPOLIA_RPC ?? "https://sepolia.base.org";
const REACTIVE_ADDR = required("REACTIVE_ADDR") as Address;
const VAULT_ADDR = required("VAULT_ADDR") as Address;
const WALLET_FILE = resolve(
  AGENT_DIR,
  process.env.WALLET_FILE ?? "../testnet-wallet.json",
);
const AI_MODE = process.env.AI_MODE ?? "api";
const LLM_MODEL = process.env.LLM_MODEL ?? "gpt-oss-20b";

const walletJson = JSON.parse(readFileSync(WALLET_FILE, "utf8")) as {
  address: string;
  private_key: string;
};
const account = privateKeyToAccount(walletJson.private_key as Hex);

const lasna = defineChain({
  id: 5318007,
  name: "Reactive Lasna",
  nativeCurrency: { name: "Lasna REACT", symbol: "lREACT", decimals: 18 },
  rpcUrls: { default: { http: [LASNA_RPC] } },
  blockExplorers: {
    default: { name: "Reactscan", url: "https://lasna.reactscan.net" },
  },
});

const lasnaPublic = createPublicClient({ chain: lasna, transport: http() });
const lasnaWallet = createWalletClient({
  account,
  chain: lasna,
  transport: http(),
});
const basePublic = createPublicClient({
  chain: baseSepolia,
  transport: http(BASE_RPC),
});

// ---- ABIs -----------------------------------------------------------------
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

const vaultAbi = [
  {
    type: "function",
    name: "positions",
    stateMutability: "view",
    inputs: [{ name: "", type: "address" }],
    outputs: [
      { name: "collateral", type: "uint256" },
      { name: "entryPrice", type: "int256" },
      { name: "open", type: "bool" },
    ],
  },
  {
    type: "event",
    name: "PositionClosedByGuardian",
    inputs: [
      { name: "user", type: "address", indexed: true },
      { name: "collateralReturned", type: "uint256" },
      { name: "reasonCode", type: "uint8" },
      { name: "evidenceHash", type: "bytes32" },
    ],
  },
  {
    type: "event",
    name: "PositionPartiallyClosedByGuardian",
    inputs: [
      { name: "user", type: "address", indexed: true },
      { name: "collateralReturned", type: "uint256" },
      { name: "collateralRemaining", type: "uint256" },
      { name: "reasonCode", type: "uint8" },
      { name: "evidenceHash", type: "bytes32" },
    ],
  },
] as const;

// ---- evidence logging ------------------------------------------------------
function logEvidence(lines: string) {
  appendFileSync(EVIDENCE_FILE, lines.endsWith("\n") ? lines : lines + "\n");
  console.log(lines);
}

function readOriginTx(): string {
  try {
    if (existsSync(ORIGIN_FILE)) {
      const j = JSON.parse(readFileSync(ORIGIN_FILE, "utf8")) as {
        originTx?: string;
      };
      if (j.originTx) return j.originTx;
    }
  } catch {
    /* fall through */
  }
  return "(see demo output — origin tx recorded by run-demo.sh)";
}

// ---- review handling --------------------------------------------------------
async function handleReviewRequest(
  requestId: bigint,
  user: Address,
  price: bigint,
  triggerPrice: bigint,
  reactiveTx: Hex,
) {
  console.log(
    `[sentinel] AiReviewRequested #${requestId} user=${user} price=${price} trigger=${triggerPrice} reactiveTx=${reactiveTx}`,
  );
  // Enrich from the vault on Base Sepolia.
  let collateral = 0n;
  let entryPrice = 0n;
  let open = false;
  try {
    const pos = await basePublic.readContract({
      address: VAULT_ADDR,
      abi: vaultAbi,
      functionName: "positions",
      args: [user],
    });
    [collateral, entryPrice, open] = pos;
  } catch (err) {
    console.error("[sentinel] vault read failed, continuing with zeros:", err);
  }
  const recentMovePct =
    entryPrice !== 0n
      ? Math.round((Number(price - entryPrice) / Number(entryPrice)) * 10000) /
        100
      : 0;
  const snapshot: PositionSnapshot = {
    user,
    priceAtTrigger: price,
    triggerPrice,
    entryPrice,
    collateralWei: collateral,
    recentMovePct,
  };

  const verdict = await decide(snapshot);
  const reasonHash = keccak256(toBytes(verdict.reason));
  const prompt = buildPrompt(snapshot);
  console.log(`[sentinel] prompt:\n${prompt}`);
  console.log(
    `[sentinel] verdict: ${verdict.verdict} @${verdict.confidence} — ${verdict.reason}`,
  );

  const verdictTx = await lasnaWallet.writeContract({
    address: REACTIVE_ADDR,
    abi: reactiveAbi,
    functionName: "submitVerdict",
    args: [
      requestId,
      verdictToEnum(verdict.verdict),
      verdict.confidence,
      reasonHash,
    ],
  });
  const receipt = await lasnaPublic.waitForTransactionReceipt({
    hash: verdictTx,
    timeout: 120_000,
  });
  console.log(
    `[sentinel] submitVerdict tx ${verdictTx} status=${receipt.status}`,
  );

  logEvidence(
    [
      "",
      `## AI review #${requestId} — ${new Date().toISOString()}`,
      "",
      `- Origin event tx (Base Sepolia, PriceUpdated): ${readOriginTx()}`,
      `- Reactive tx (Lasna, AiReviewRequested #${requestId}): ${reactiveTx}`,
      `- Snapshot: user ${user}, price ${price}, trigger ${triggerPrice}, entry ${entryPrice}, collateral ${collateral} wei, position open: ${open}, recent move ${recentMovePct}%`,
      `- Model: ${AI_MODE === "mock" ? "MOCK (rehearsal)" : `${LLM_MODEL} via Pollinations (AI_MODE=api)`}`,
      `- Verdict: **${verdict.verdict}** @ confidence ${verdict.confidence} — "${verdict.reason}"`,
      `- Verdict tx (Lasna, submitVerdict): ${verdictTx} (status ${receipt.status})`,
    ].join("\n"),
  );
}

// ---- main -------------------------------------------------------------------
async function main() {
  console.log("[sentinel] starting");
  console.log(`[sentinel] agent EOA: ${account.address}`);
  console.log(`[sentinel] reactive: ${REACTIVE_ADDR} (Lasna)`);
  console.log(`[sentinel] vault: ${VAULT_ADDR} (Base Sepolia)`);
  console.log(`[sentinel] AI_MODE=${AI_MODE} model=${LLM_MODEL}`);
  const lasnaBlock = await lasnaPublic.getBlockNumber();
  const baseBlock = await basePublic.getBlockNumber();
  console.log(
    `[sentinel] connected: Lasna block ${lasnaBlock}, Base Sepolia block ${baseBlock}`,
  );

  // Callback watcher: appends the closing hop when the guardian acts.
  basePublic.watchContractEvent({
    address: VAULT_ADDR,
    abi: vaultAbi,
    eventName: "PositionClosedByGuardian",
    onLogs: (logs) => {
      for (const log of logs) {
        logEvidence(
          `- Callback tx (Base Sepolia, PositionClosedByGuardian, user ${log.args.user}, reasonCode ${log.args.reasonCode}, returned ${log.args.collateralReturned} wei): ${log.transactionHash}`,
        );
      }
    },
    onError: (err) => console.error("[sentinel] vault watcher error:", err),
  });
  basePublic.watchContractEvent({
    address: VAULT_ADDR,
    abi: vaultAbi,
    eventName: "PositionPartiallyClosedByGuardian",
    onLogs: (logs) => {
      for (const log of logs) {
        logEvidence(
          `- Callback tx (Base Sepolia, PositionPartiallyClosedByGuardian, user ${log.args.user}, reasonCode ${log.args.reasonCode}, returned ${log.args.collateralReturned} wei, remaining ${log.args.collateralRemaining} wei): ${log.transactionHash}`,
        );
      }
    },
    onError: (err) => console.error("[sentinel] vault watcher error:", err),
  });

  lasnaPublic.watchContractEvent({
    address: REACTIVE_ADDR,
    abi: reactiveAbi,
    eventName: "AiReviewRequested",
    onLogs: (logs) => {
      for (const log of logs) {
        const { requestId, user, price, triggerPrice } = log.args;
        if (
          requestId === undefined ||
          user === undefined ||
          price === undefined ||
          triggerPrice === undefined
        ) {
          continue;
        }
        handleReviewRequest(
          requestId,
          user,
          price,
          triggerPrice,
          log.transactionHash,
        ).catch((err) =>
          console.error(`[sentinel] review #${requestId} failed:`, err),
        );
      }
    },
    onError: (err) => console.error("[sentinel] reactive watcher error:", err),
  });

  console.log("[sentinel] watching… (Ctrl-C to stop)");
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
