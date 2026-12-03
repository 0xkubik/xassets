#!/usr/bin/env bash
# Runs the strategy simulation over the 5-year price window for one or several fuzzer seeds, one run
# at a time. Borrowers bring a basket of collateral: a third BTC, a third ETH, a third SOL.
#
#   bash test/invariant/scripts/run_simulations.sh                  # seed 1
#   SEEDS="1 2 3 4 5" bash test/invariant/scripts/run_simulations.sh
#   SEEDS="1" RELEVER=0 bash test/invariant/scripts/run_simulations.sh   # passive borrowers
#
# RELEVER: 1 active borrowers (default), 0 passive. STEP_DAYS: simulation step, 5 by default.
# Reports: test/invariant/reports/json/<mode>_step<STEP_DAYS>_seed<SEED>/s<N>.json
# Logs:    test/invariant/reports/logs/<same name>.log (with the run time at the end)
set -euo pipefail
cd "$(dirname "$0")/../../.."

SEEDS=${SEEDS:-"1"}
STEP_DAYS=${STEP_DAYS:-5}
RELEVER=${RELEVER:-1}
MODE=$([ "$RELEVER" = 1 ] && echo active || echo passive)
LOG_DIR=test/invariant/reports/logs
mkdir -p "$LOG_DIR"

forge build

for seed in $SEEDS; do
  run_id="${MODE}_step${STEP_DAYS}_seed${seed}"
  log="$LOG_DIR/${run_id}.log"
  started=$(date +%s)
  echo "[$(date +%T)] start $run_id"
  marker=$(mktemp)
  RUN_ID=$run_id STEP_DAYS=$STEP_DAYS RELEVER=$RELEVER \
    forge test --match-contract StrategiesTest --match-test invariant_strategies \
    --fuzz-seed "$seed" -vv >"$log" 2>&1 || echo "forge exited with an error, see $log"
  # the reports are written on the last fuzzer call; forge may still be killed while finishing
  written=$(find "test/invariant/reports/json/$run_id" -name 's*.json' -newer "$marker" 2>/dev/null | wc -l | tr -d ' ')
  rm -f "$marker"
  echo "reports written: $written" | tee -a "$log"
  took=$(( $(date +%s) - started ))
  echo "run time: ${took}s" >>"$log"
  echo "[$(date +%T)] done  $run_id in ${took}s"
done
echo "reports: test/invariant/reports/json/"
