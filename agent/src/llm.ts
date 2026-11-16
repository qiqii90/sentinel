/**
 * LLM verdict client.
 *
 * Phase 4 implements the real call (Anthropic or OpenAI chat API, key from
 * env only). The mock mode below is deterministic and exists ONLY so the
 * on-chain loop can be rehearsed without a key — the recorded demo and the
 * live system must run AI_MODE=api, because the track requires the model
 * to be genuinely in the decision path.
 */

export interface PositionSnapshot {
  user: string;
  priceAtTrigger: bigint;
  triggerPrice: bigint;
  entryPrice: bigint;
  collateralWei: bigint;
  /** Price move over the lookback window, in percent, e.g. -18.5 */
  recentMovePct: number;
}

export type VerdictKind = "Close" | "Hold" | "ClosePartial";

export interface Verdict {
  verdict: VerdictKind;
  /** 0-100 */
  confidence: number;
  /** One or two sentences; hashed on-chain, full text kept in the log. */
  reason: string;
}

const VERDICT_TO_ENUM: Record<VerdictKind, number> = {
  Close: 1,
  Hold: 2,
  ClosePartial: 3,
};

export function verdictToEnum(v: VerdictKind): number {
  return VERDICT_TO_ENUM[v];
}

/** Build the risk-analyst prompt. The model must answer with strict JSON. */
export function buildPrompt(s: PositionSnapshot): string {
  return [
    "You are the risk analyst for a leveraged position guardian.",
    "A reactive contract has frozen a protection trigger and needs a decision.",
    "",
    `Position owner: ${s.user}`,
    `Trigger price: ${s.triggerPrice}`,
    `Price at trigger: ${s.priceAtTrigger}`,
    `Entry price: ${s.entryPrice}`,
    `Collateral (wei): ${s.collateralWei}`,
    `Recent price move: ${s.recentMovePct}%`,
    "",
    "Decide: Close (exit fully now), Hold (noise, keep the position), or",
    "ClosePartial (reduce risk, keep part open). Weigh whether the move",
    "looks like a brief wick or a continuing trend against the position.",
    'Answer with ONLY this JSON: {"verdict":"Close|Hold|ClosePartial","confidence":0-100,"reason":"..."}',
  ].join("\n");
}

export async function decide(snapshot: PositionSnapshot): Promise<Verdict> {
  const mode = process.env.AI_MODE ?? "api";
  if (mode === "mock") return mockDecide(snapshot);
  return apiDecide(snapshot);
}

/** Deterministic rehearsal verdict: closes on any trigger breach. */
function mockDecide(s: PositionSnapshot): Verdict {
  return {
    verdict: "Close",
    confidence: 90,
    reason: `MOCK MODE: price ${s.priceAtTrigger} breached trigger ${s.triggerPrice}; rehearsal verdict.`,
  };
}

async function apiDecide(_snapshot: PositionSnapshot): Promise<Verdict> {
  // TODO(phase-4): POST buildPrompt(_snapshot) to the configured LLM API
  // with process.env.LLM_API_KEY, parse the strict-JSON reply, validate
  // the shape, and return it. Throw on any parse failure so a malformed
  // model reply can never become an on-chain verdict.
  throw new Error("apiDecide not implemented yet (phase 4)");
}
