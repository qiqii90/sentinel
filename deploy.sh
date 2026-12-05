#!/usr/bin/env bash
# Sentinel phase 3 — funding check, deployment, wiring, reserves.
#
# One-currency funding model: the dedicated testnet wallet needs Base
# Sepolia ETH only. This script:
#   0. Checks the Base Sepolia balance (needs >= ~0.045 ETH; aborts with a
#      clear message otherwise — fund via a public Base Sepolia faucet).
#   1. Swaps 0.035 ETH -> 3.5 lREACT via the Reactive faucet contract on
#      Base Sepolia (skipped if the Lasna balance is already >= 3).
#   2. Deploys MockPriceFeed (Base Sepolia, start price 3000).
#   3. Deploys SentinelReactive (Lasna) with 1 lREACT, trigger 2700.
#   4. Deploys SentinelVault (Base Sepolia) bound to the callback proxy
#      and the reactive contract.
#   5. Wires setRecipient(vault), setAiAgent(wallet), setHardFloor(2400).
#   6. Tops up balances: +2 lREACT to the reactive contract (reactive-tx
#      reserves), +0.01 ETH to the vault (callback reserves). In
#      reactive-lib-omni v0.1.0 the payers hold their own balance and the
#      providers pull via pay(); there is no depositTo() in this version.
#   7. Verifies debt() == 0 on both providers and writes agent/.env +
#      docs/deployment.txt.
#
# The wallet key is read from testnet-wallet.json in memory and never
# printed. Re-running is refused unless FORCE=1 (addresses are immutable
# once the vault is constructed).
set -euo pipefail

export PATH="$HOME/.foundry/bin:$PATH"
export NO_PROXY=localhost,127.0.0.1
export no_proxy=localhost,127.0.0.1

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT/contracts"

BASE_RPC="${BASE_SEPOLIA_RPC:-https://sepolia.base.org}"
LASNA_RPC="${LASNA_RPC:-https://lasna-rpc.rnk.dev/}"
FAUCET=0x2afaFD298b23b62760711756088F75B7409f5967
PROXY=0x476F44b11F5C942c58f4c8E3d0300E5710743585
SYSTEM=0x8888888888888888888888888888888888888888

if [ -f "$ROOT/docs/deployment.txt" ] && [ "${FORCE:-}" != "1" ]; then
  echo "docs/deployment.txt exists — already deployed. Set FORCE=1 to redeploy."
  exit 1
fi

PK="$(python3 -c "import json;print(json.load(open('$ROOT/testnet-wallet.json'))['private_key'])")"
WALLET="$(python3 -c "import json;print(json.load(open('$ROOT/testnet-wallet.json'))['address'])")"
echo "wallet: $WALLET"

bal() { cast balance "$1" --rpc-url "$2"; }
to_eth() { python3 -c "import sys;print(int(sys.argv[1])/1e18)" "$1"; }

BASE_BAL="$(bal "$WALLET" "$BASE_RPC")"
echo "Base Sepolia balance: $(to_eth "$BASE_BAL") ETH"
LASNA_PRE="$(bal "$WALLET" "$LASNA_RPC")"
# If the lREACT swap already happened (>= 3 lREACT on Lasna), the Base side
# only needs deploys + the 0.01 vault top-up + gas.
if [ "$(python3 -c "print(1 if $LASNA_PRE >= 3000000000000000000 else 0)")" = "1" ]; then
  MIN_WEI=12000000000000000
else
  MIN_WEI=45000000000000000
fi
if [ "$(python3 -c "print(1 if $BASE_BAL < $MIN_WEI else 0)")" = "1" ]; then
  cat <<EOF
!! INSUFFICIENT FUNDS: need at least 0.045 Base Sepolia ETH, have $(to_eth "$BASE_BAL").
   Fund $WALLET from a public Base Sepolia faucet, e.g.:
     - Google Cloud Web3 faucet: https://cloud.google.com/application/web3/faucet/base/sepolia
     - Superchain faucet:        https://app.optimism.io/faucet
     - Coinbase CDP faucet:      https://portal.cdp.coinbase.com/products/faucet
   Then re-run ./deploy.sh
EOF
  exit 2
fi

LASNA_BAL="$(bal "$WALLET" "$LASNA_RPC")"
echo "Lasna balance: $(to_eth "$LASNA_BAL") lREACT"
if [ "$(python3 -c "print(1 if $LASNA_BAL < 3000000000000000000 else 0)")" = "1" ]; then
  echo "-- swapping 0.032 ETH -> 3.2 lREACT via faucet contract"
  cast send "$FAUCET" "request(address)" "$WALLET" --value 0.032ether \
    --rpc-url "$BASE_RPC" --private-key "$PK" >/dev/null
  for i in $(seq 1 60); do
    LASNA_BAL="$(bal "$WALLET" "$LASNA_RPC")"
    [ "$(python3 -c "print(1 if $LASNA_BAL >= 3000000000000000000 else 0)")" = "1" ] && break
    sleep 5
  done
  echo "   Lasna balance now: $(to_eth "$LASNA_BAL") lREACT"
fi

create() { # create <rpc> <contract> [forge create args...] -> prints address
  local rpc="$1" contract="$2"; shift 2
  forge create "$contract" --broadcast --rpc-url "$rpc" --private-key "$PK" "$@" 2>/dev/null \
    | grep -E "Deployed to:" | awk '{print $3}'
}

echo "-- deploying MockPriceFeed (Base Sepolia)"
FEED="$(create "$BASE_RPC" src/origin/MockPriceFeed.sol:MockPriceFeed --constructor-args 3000)"
echo "   feed: $FEED"

echo "-- deploying SentinelReactive (Lasna, trigger 2700, +1 lREACT)"
REACTIVE="$(create "$LASNA_RPC" src/reactive/SentinelReactive.sol:SentinelReactive \
  --value 1ether --constructor-args "$FEED" "$WALLET" 2700)"
echo "   reactive: $REACTIVE"

echo "-- deploying SentinelVault (Base Sepolia)"
VAULT="$(create "$BASE_RPC" src/origin/SentinelVault.sol:SentinelVault \
  --constructor-args "$PROXY" "$REACTIVE" "$FEED")"
echo "   vault: $VAULT"

echo "-- wiring"
cast send "$REACTIVE" "setRecipient(address)" "$VAULT" --rpc-url "$LASNA_RPC" --private-key "$PK" >/dev/null
cast send "$REACTIVE" "setAiAgent(address)" "$WALLET" --rpc-url "$LASNA_RPC" --private-key "$PK" >/dev/null
cast send "$REACTIVE" "setHardFloor(int256)" 2400 --rpc-url "$LASNA_RPC" --private-key "$PK" >/dev/null
echo "   recipient + aiAgent + hardFloor set"

echo "-- topping up reserves (plain transfers; lib v0.1.0 balance model)"
cast send "$REACTIVE" --value 2ether --rpc-url "$LASNA_RPC" --private-key "$PK" >/dev/null
cast send "$VAULT" --value 0.01ether --rpc-url "$BASE_RPC" --private-key "$PK" >/dev/null

echo "-- debt checks (must be 0)"
DEBT_R="$(cast call "$SYSTEM" "debt(address)(uint256)" "$REACTIVE" --rpc-url "$LASNA_RPC")"
DEBT_V="$(cast call "$PROXY" "debt(address)(uint256)" "$VAULT" --rpc-url "$BASE_RPC")"
echo "   reactive debt: $DEBT_R | vault debt: $DEBT_V"

cat > "$ROOT/agent/.env" <<EOF
LASNA_RPC=$LASNA_RPC
BASE_SEPOLIA_RPC=$BASE_RPC
REACTIVE_ADDR=$REACTIVE
VAULT_ADDR=$VAULT
FEED_ADDR=$FEED
WALLET_FILE=../testnet-wallet.json
AI_MODE=api
LLM_MODEL=gpt-oss-20b
EOF

cat > "$ROOT/docs/deployment.txt" <<EOF
Deployed: $(date -u +%FT%TZ)
Wallet (owner/agent/user): $WALLET
MockPriceFeed    Base Sepolia (84532): $FEED
SentinelReactive Lasna (5318007):      $REACTIVE
SentinelVault    Base Sepolia (84532): $VAULT
Policy: trigger 2700, hard floor 2400, start price 3000, demo crash 2550
Debt after funding: reactive=$DEBT_R vault=$DEBT_V
EOF

echo
echo "== DEPLOYED =="
cat "$ROOT/docs/deployment.txt"
