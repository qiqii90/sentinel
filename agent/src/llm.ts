/**
 * LLM verdict client.
 *
 * AI_MODE=api (the live mode, required for the recorded demo): POSTs the
 * risk prompt to an OpenAI-compatible chat API — by default Pollinations
 * (text.pollinations.ai) with the key supplied at run time via the
 * connector surrogate in LLM_API_KEY. The key comes from env ONLY and is
 * never committed or logged.
 *
 * AI_MODE=mock: deterministic rehearsal verdict. Exists ONLY so the
 * on-chain loop can be rehearsed without a model. The recorded demo and
 * the live system run AI_MODE=api, because the track requires the model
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

/** Parse + validate a model reply. Throws on anything malformed so a bad
 *  reply can never become an on-chain verdict. */
export function parseVerdict(text: string): Verdict {
  const cleaned = text.replace(/```(?:json)?/g, "").trim();
  const start = cleaned.indexOf("{");
  const end = cleaned.lastIndexOf("}");
  if (start < 0 || end <= start) {
    throw new Error(`LLM reply has no JSON object: ${text.slice(0, 200)}`);
  }
  const parsed = JSON.parse(cleaned.slice(start, end + 1)) as {
    verdict?: unknown;
    confidence?: unknown;
    reason?: unknown;
  };
  const verdict = parsed.verdict;
  if (verdict !== "Close" && verdict !== "Hold" && verdict !== "ClosePartial") {
    throw new Error(`LLM verdict invalid: ${JSON.stringify(parsed.verdict)}`);
  }
  const confRaw = Number(parsed.confidence);
  if (!Number.isFinite(confRaw)) {
    throw new Error(`LLM confidence invalid: ${JSON.stringify(parsed.confidence)}`);
  }
  const confidence = Math.max(0, Math.min(100, Math.round(confRaw)));
  const reason =
    typeof parsed.reason === "string" && parsed.reason.trim().length > 0
      ? parsed.reason.trim().slice(0, 500)
      : "Model gave no reason.";
  return { verdict, confidence, reason };
}

async function apiDecide(snapshot: PositionSnapshot): Promise<Verdict> {
  const baseUrl = (
    process.env.LLM_BASE_URL ?? "https://text.pollinations.ai/openai"
  ).replace(/\/+$/, "");
  const model = process.env.LLM_MODEL ?? "gpt-oss-20b";
  const apiKey = process.env.LLM_API_KEY;
  if (!apiKey) {
    throw new Error("LLM_API_KEY is not set (env only; see agent/run_agent.py)");
  }
  // The free Pollinations lane is quota'd per egress IP and fluctuates
  // minute to minute; retry transient quota/rate/server failures with
  // spacing instead of failing the whole review on the first 402.
  let res: Response | undefined;
  for (let attempt = 1; attempt <= 8; attempt++) {
    res = await fetch(`${baseUrl}/chat/completions`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${apiKey}`,
      },
      body: JSON.stringify({
        model,
        messages: [{ role: "user", content: buildPrompt(snapshot) }],
        temperature: 0.2,
      }),
      signal: AbortSignal.timeout(90_000),
    });
    if (res.ok) break;
    const retryable = res.status === 402 || res.status === 429 || res.status >= 500;
    if (!retryable || attempt === 8) break;
    console.log(
      `[sentinel] LLM HTTP ${res.status} (attempt ${attempt}/8) — retrying in 20s`,
    );
    await new Promise((r) => setTimeout(r, 20_000));
  }
  if (!res || !res.ok) {
    const body = res ? await res.text().catch(() => "") : "";
    throw new Error(`LLM HTTP ${res?.status}: ${body.slice(0, 200)}`);
  }
  const json = (await res.json()) as {
    choices?: Array<{ message?: { content?: string } }>;
  };
  const content = json.choices?.[0]?.message?.content;
  if (!content) throw new Error("LLM reply missing message content");
  return parseVerdict(content);
}
