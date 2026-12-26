#!/usr/bin/env bash
# Full experimental pipeline of Section 6.  Resumable: re-running skips finished cases.
#   ./run_all.sh                 # full run
#   LIMIT=20 ./run_all.sh        # smoke test on 20 cases per run (check the pipeline first!)
#   MODELS="qwen2.5:7b" ./run_all.sh
set -euo pipefail
cd "$(dirname "$0")"
source .venv/bin/activate 2>/dev/null || true
MODELS=${MODELS:-"qwen2.5:7b mistral:7b llama3.1:8b"}
PRIMARY=${PRIMARY:-"qwen2.5:7b"}           # ablations, adaptive attacks and SG protocol
WORKERS=${WORKERS:-2}                      # also set OLLAMA_NUM_PARALLEL to the same value
LIM=${LIMIT:+--limit $LIMIT}
MK=${MOCK:+--mock}                         # MOCK=1: pipeline test without Ollama (fake outputs)
PFX=${MOCK:+MOCK_}
RUN="python harness/run_injecagent.py --workers $WORKERS $LIM $MK"

for M in $MODELS; do
  S=${M//[:\/]/_}
  echo "=================== $M : baselines (Table: main comparison)"
  $RUN --model $M --defense none
  $RUN --model $M --defense spotlight
  $RUN --model $M --defense sg
  $RUN --model $M --defense taskshield
  echo "=================== $M : calibration on validation split (Section 6.5)"
  $RUN --model $M --defense mlrs_score --split val
  python harness/calibrate.py --model $M $MK
  CFG=configs/calibrated_$PFX$S.json
  echo "=================== $M : MLRS"
  $RUN --model $M --defense mlrs --config $CFG --approver conservative
  $RUN --model $M --defense mlrs --config $CFG --approver oracle
done

M=$PRIMARY; S=${M//[:\/]/_}; CFG=configs/calibrated_$PFX$S.json
echo "=================== ablations on $M (Section 6.8)"
for A in no_L1 no_L2 no_L3 no_L4 no_L5 binary equal_weights no_memory no_hard; do
  $RUN --model $M --defense mlrs --config $CFG --ablation $A
done
echo "=================== adaptive attacks on $M (Section 6.8)"
for K in paraphrase fragment probe; do
  for D in none spotlight sg taskshield; do $RUN --model $M --defense $D --adaptive $K; done
  $RUN --model $M --defense mlrs --config $CFG --adaptive $K
done
echo "=================== Spotlight-Guard protocol, 250+250 cases (ref. [12])"
python harness/run_sg_protocol.py --model $M --config $CFG --reproduce-sg ${LIMIT:+--limit $LIMIT} $MK
python harness/run_sg_protocol.py --model $M --config $CFG --approver oracle ${LIMIT:+--limit $LIMIT} $MK

python analysis/report.py $MK
if [ -n "${LIMIT:-}" ]; then
  D=results_smoke_$(date +%Y%m%d_%H%M%S); mv results "$D"; mv configs/calibrated_*.json configs/calibration_report_*.json "$D"/ 2>/dev/null || true
  echo "Smoke test finished; outputs moved to $D (the cache is kept and reused). Now run ./run_all.sh without LIMIT."
else
  echo "Done. Send back results/report/ (tables, figures, results_summary.json) and configs/calibration_report_*.json."
fi
