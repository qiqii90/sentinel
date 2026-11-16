#!/usr/bin/env bash
# Sentinel end-to-end demo (phase 5 completes this).
#
# Preconditions: contracts deployed + funded (BUILD-PLAN phase 3),
# agent service running in another terminal (cd agent && npm start).
#
# Sequence:
#   1. cast: open a demo position on SentinelVault (Base Sepolia).
#   2. cast: MockPriceFeed.setPrice() below the trigger  -> origin event tx.
#   3. Watch: agent logs the LLM verdict; Lasna shows submitVerdict tx.
#   4. Watch: Base Sepolia shows the callback tx + PositionClosedByGuardian.
#   5. Print all four tx hashes in order for docs/loop-evidence.md.
set -euo pipefail
echo "run-demo.sh is a phase-5 deliverable; see demo/VIDEO-SCRIPT.md"
