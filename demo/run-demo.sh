#!/usr/bin/env bash
# Sentinel end-to-end demo.
#
# Preconditions:
#   - Contracts deployed + funded (BUILD-PLAN phase 3); addresses in
#     agent/.env (FEED_ADDR, VAULT_ADDR, REACTIVE_ADDR).
#   - The AI agent is running in another terminal:
#         cd agent && python3 run_agent.py
#     (AI_MODE=api for the real demo; the agent logs the verdict and the
#     tx hashes into docs/loop-evidence.md.)
#
# Sequence:
#   1. Set the feed price to the calm level (3000).
#   2. Open a demo position on SentinelVault (0.01 test ETH collateral).
#   3. Crash the price to 2550 — below the 2700 trigger, above the 2400
#      hard floor, so the AI review path (not the fallback) must fire.
#      This setPrice tx is the ORIGIN event of the loop.
#   4. Poll the vault until the guardian closes the position.
#   5. Print every tx hash in order.
set -euo pipefail

export PATH="$HOME/.foundry/bin:$PATH"
export NO_PROXY=localhost,127.0.0.1
export no_proxy=localhost,127.0.0.1

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE_RPC="${BASE_SEPOLIA_RPC:-https://sepolia.base.org}"
LASNA_RPC="${LASNA_RPC:-https://lasna-rpc.rnk.dev/}"

# Addresses from agent/.env
get_env() { grep -E "^$1=" "$ROOT/agent/.env" | tail -1 | cut -d= -f2-; }
FEED_ADDR="$(get_env FEED_ADDR)"
VAULT_ADDR="$(get_env VAULT_ADDR)"
REACTIVE_ADDR="$(get_env REACTIVE_ADDR)"
: "${FEED_ADDR:?FEED_ADDR missing in agent/.env}"
: "${VAULT_ADDR:?VAULT_ADDR missing in agent/.env}"
: "${REACTIVE_ADDR:?REACTIVE_ADDR missing in agent/.env}"

# Dedicated testnet wallet key — extracted in memory, never printed.
PK="$(python3 -c "import json;print(json.load(open('$ROOT/testnet-wallet.json'))['private_key'])")"
USER="$(python3 -c "import json;print(json.load(open('$ROOT/testnet-wallet.json'))['address'])")"

send() { # send <rpc> <to> <sig> [args...] [--value X] -> prints tx hash
  local rpc="$1" to="$2" sig="$3"; shift 3
  cast send "$to" "$sig" "$@" --rpc-url "$rpc" --private-key "$PK" --json \
    | python3 -c "import json,sys;print(json.load(sys.stdin)['transactionHash'])"
}

echo "== Sentinel demo =="
echo "user=$USER feed=$FEED_ADDR vault=$VAULT_ADDR reactive=$REACTIVE_ADDR"

echo "-- 1. calm price 3000"
TX_CALM="$(send "$BASE_RPC" "$FEED_ADDR" "setPrice(int256)" 3000)"
echo "   setPrice tx: $TX_CALM"

echo "-- 2. open position (0.01 ETH collateral)"
TX_OPEN="$(send "$BASE_RPC" "$VAULT_ADDR" "openPosition()" --value 0.004ether)"
echo "   openPosition tx: $TX_OPEN"

START_BLOCK="$(cast block-number --rpc-url "$BASE_RPC")"
echo "-- 3. crash price to 2550 (origin event; trigger 2700, hard floor 2400)"
TX_ORIGIN="$(send "$BASE_RPC" "$FEED_ADDR" "setPrice(int256)" 2550)"
echo "   origin tx: $TX_ORIGIN"
printf '{"originTx": "%s", "at": "%s"}\n' "$TX_ORIGIN" "$(date -u +%FT%TZ)" > "$ROOT/demo/last-origin.json"

echo "-- 4. waiting for the guardian (agent verdict -> callback)…"
CLOSED=""
for i in $(seq 1 48); do
  OPEN="$(cast call "$VAULT_ADDR" "positions(address)(uint256,int256,bool)" "$USER" --rpc-url "$BASE_RPC" | sed -n 3p)"
  if [ "$OPEN" = "false" ]; then CLOSED=1; break; fi
  sleep 5
done
if [ -z "$CLOSED" ]; then
  echo "!! position still open after 240s — check the agent log and docs/loop-evidence.md"
  exit 1
fi
echo "   position closed by guardian"

echo "-- 5. callback tx on Base Sepolia"
TX_CALLBACK="$(cast logs --rpc-url "$BASE_RPC" --address "$VAULT_ADDR" \
  "PositionClosedByGuardian(address,uint256,uint8,bytes32)" \
  --from-block "$START_BLOCK" --json \
  | python3 -c "import json,sys;logs=json.load(sys.stdin);print(logs[-1]['transactionHash'] if logs else 'NOT FOUND')")"

echo
echo "================ FULL LOOP ================"
echo "1. Origin event tx   (Base Sepolia): $TX_ORIGIN"
echo "2. Reactive tx       (Lasna):        see docs/loop-evidence.md (AiReviewRequested)"
echo "3. AI verdict tx     (Lasna):        see docs/loop-evidence.md (submitVerdict)"
echo "4. Callback tx       (Base Sepolia): $TX_CALLBACK"
echo "==========================================="
