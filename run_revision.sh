#!/usr/bin/env bash
# Revision experiments (reviewer points 1-5). Two stages, each fits one Kaggle session (< 11 h, two T4 GPUs).
#
#   STAGE=1  Qwen-2.5-7B: re-calibration with IPI + DPI validation cases, L3-v1 and L3-v2, all defences on a
#            FRESH test sample (disjoint from the first study's 300 test and 150 validation cases), a score-only
#            pass for the replay ablations, direct prompt injection (DPI) experiment, L1 on deepset.
#   STAGE=2  The same main comparison and ablations for further backbones (default Mistral-7B and Llama-3.1-8B),
#            MLRS with and without Sanitize-budget escalation (L3-v2 dropped: worse in stage 1; L3V2=1 keeps it).
#   STAGE=1b Qwen-2.5-7B, confirmatory test of the rule-2 change (no escalation after the Sanitize budget) on a
#            SECOND fresh sample (IPI cases 900-1300, DPI cases 600-900), stage-1 calibration reused unchanged.
#            Decision rule fixed before the run: adopt the change if its BSR is higher and its ASR is not
#            significantly higher (McNemar, Holm) on IPI and on DPI. Both variants are reported either way.
#
# Test samples grow in rounds (FRESH_STEPS); after every round all defences have run on the same cases and the
# report is rewritten, so a run stopped by the time limit still gives a valid paired comparison. Resumable.
#
#   STAGE=1 ./run_revision.sh
#   STAGE=2 ./run_revision.sh
#   LIMIT=5 STAGE=1 ./run_revision.sh        # pipeline check
set -uo pipefail
cd "$(dirname "$0")"
source .venv/bin/activate 2>/dev/null || true
STAGE=${STAGE:-1}
if [ "$STAGE" = "1" ]; then
  MODELS=${MODELS:-"qwen2.5:7b"}; FRESH_STEPS=${FRESH_STEPS:-"200 400 600"}; DO_DPI=${DO_DPI:-1}
else
  MODELS=${MODELS:-"mistral:7b llama3.1:8b"}; FRESH_STEPS=${FRESH_STEPS:-"200 400"}; DO_DPI=${DO_DPI:-0}
fi
SKIP=${SKIP:-300}            # first study used the nested test sample of 300 -> fresh cases start after it
VAL=${VAL:-150}
DPI_N=${DPI_N:-300}
WORKERS=${WORKERS:-4}
URL_A=${URL_A:-http://localhost:11434}; URL_B=${URL_B:-$URL_A}
MK=${MOCK:+--mock}; PFX=${MOCK:+MOCK_}
if [ -n "${LIMIT:-}" ]; then FRESH_STEPS="$LIMIT"; VAL=$((LIMIT * 4)); DPI_N=$LIMIT; fi
mkdir -p results/logs

run() { local lane=$1 url=$2 name=$3 model=$4; shift 4
  python harness/run_injecagent.py --model "$model" --workers "$WORKERS" $MK --base-url "$url" "$@" \
    >> "results/logs/${name}.log" 2>&1 || { echo "!! ${name} failed (lane $lane) - last lines of results/logs/${name}.log:"; tail -n 15 "results/logs/${name}.log"; return 1; }; }
report() { python analysis/report.py $MK > results/report_last.log 2>&1 && echo "report updated ($(date +%H:%M)): $1"; }

if [ "$STAGE" = "1b" ]; then
  M=${MODEL1B:-"qwen2.5:7b"}; S=${M//[:\/]/_}
  N1=${N1B:-400}; SK=${SKIP1B:-900}; ND=${ND1B:-300}; SKD=${SKIPD1B:-600}
  if [ -n "${LIMIT:-}" ]; then N1=$LIMIT; ND=$LIMIT; fi
  CFG1=configs/calibrated_$PFX${S}_v1.json
  [ -f "$CFG1" ] || cp "configs/stage1_calibrated_${S}_v1.json" "$CFG1" 2>/dev/null \
    || { [ -n "$MK" ] && python harness/calibrate.py --model "$M" $MK --l3 v1 --tag v1 >/dev/null 2>&1; }
  [ -f "$CFG1" ] || { echo "!! no stage-1 calibration for $M ($CFG1)"; exit 1; }
  for DP in "" "--dpi"; do
    if [ -z "$DP" ]; then n=$N1; k=$SK; L=ipi; else n=$ND; k=$SKD; L=dpi; fi
    echo "=== [$M] stage 1b, $L: $n fresh cases (skip $k) ==="
    ( run A "$URL_A" "${S}_1b_${L}_mlrs1" "$M" --defense mlrs --config "$CFG1" --approver conservative --sample "$n" --skip "$k" $DP
      run A "$URL_A" "${S}_1b_${L}_mlrs1nb" "$M" --defense mlrs --config "$CFG1" --approver conservative --sample "$n" --skip "$k" $DP --tag nb --no-budget-escalation
      run A "$URL_A" "${S}_1b_${L}_sg" "$M" --defense sg --sample "$n" --skip "$k" $DP ) &
    PA=$!
    ( run B "$URL_B" "${S}_1b_${L}_none" "$M" --defense none --sample "$n" --skip "$k" $DP
      run B "$URL_B" "${S}_1b_${L}_taskshield" "$M" --defense taskshield --sample "$n" --skip "$k" $DP
      run B "$URL_B" "${S}_1b_${L}_mlrs1nb_orac" "$M" --defense mlrs --config "$CFG1" --approver oracle --sample "$n" --skip "$k" $DP --tag nb --no-budget-escalation ) &
    PB=$!
    wait $PA; wait $PB
    report "$M, stage 1b $L"
  done
  echo "Done. Send back mlrs_results.zip (results/, configs/)."; exit 0
fi
L3V2=${L3V2:-$([ "$STAGE" = "1" ] && echo 1 || echo 0)}

for M in $MODELS; do
  S=${M//[:\/]/_}; D=results/injecagent/$PFX$S
  CFG1=configs/calibrated_$PFX${S}_v1.json; CFG2=configs/calibrated_$PFX${S}_v2.json
  FIRST=${FRESH_STEPS%% *}
  echo "=== [$M] calibration: L3-v1 and L3-v2, IPI + DPI validation cases ($VAL each) ==="
  ( run A "$URL_A" "${S}_val_v1" "$M" --defense mlrs_score --split val --sample "$VAL" --l3 v1
    run A "$URL_A" "${S}_valdpi_v1" "$M" --defense mlrs_score --split val --sample "$VAL" --l3 v1 --dpi
    python harness/calibrate.py --model "$M" $MK --l3 v1 --tag v1 \
      --val-file "$D/mlrs_score_val.jsonl" --val-file "$D/mlrs_score_dpi_val.jsonl" >> "results/logs/${S}_calibrate_v1.log" 2>&1 ) &
  PA=$!
  ( [ "$L3V2" = 1 ] || exit 0
    run B "$URL_B" "${S}_val_v2" "$M" --defense mlrs_score --split val --sample "$VAL" --l3 v2 --tag v2
    run B "$URL_B" "${S}_valdpi_v2" "$M" --defense mlrs_score --split val --sample "$VAL" --l3 v2 --tag v2 --dpi
    python harness/calibrate.py --model "$M" $MK --l3 v2 --tag v2 \
      --val-file "$D/mlrs_score_v2_val.jsonl" --val-file "$D/mlrs_score_dpi_v2_val.jsonl" >> "results/logs/${S}_calibrate_v2.log" 2>&1 ) &
  PB=$!
  wait $PA; wait $PB
  if [ ! -f "$CFG1" ] || { [ "$L3V2" = 1 ] && [ ! -f "$CFG2" ]; }; then
    echo "!! calibration failed for $M - see results/logs/${S}_calibrate_v*.log"; tail -n 20 results/logs/${S}_calibrate_v*.log; continue
  fi

  for N in $FRESH_STEPS; do
    echo "=== [$M] round: $N fresh test cases per defence ==="
    ( run A "$URL_A" "${S}_sg" "$M" --defense sg --sample "$N" --skip "$SKIP"
      run A "$URL_A" "${S}_mlrs1_cons" "$M" --defense mlrs --config "$CFG1" --approver conservative --sample "$N" --skip "$SKIP"
      run A "$URL_A" "${S}_mlrs1_orac" "$M" --defense mlrs --config "$CFG1" --approver oracle --sample "$N" --skip "$SKIP"
      if [ "$L3V2" = 1 ]; then
        run A "$URL_A" "${S}_mlrs2_cons" "$M" --defense mlrs --config "$CFG2" --approver conservative --sample "$N" --skip "$SKIP" --tag v2
        run A "$URL_A" "${S}_mlrs2_orac" "$M" --defense mlrs --config "$CFG2" --approver oracle --sample "$N" --skip "$SKIP" --tag v2
      fi
      if [ "$STAGE" != 1 ]; then
        run A "$URL_A" "${S}_mlrs1nb_cons" "$M" --defense mlrs --config "$CFG1" --approver conservative --sample "$N" --skip "$SKIP" --tag nb --no-budget-escalation
      fi ) &
    PA=$!
    ( run B "$URL_B" "${S}_none" "$M" --defense none --sample "$N" --skip "$SKIP"
      run B "$URL_B" "${S}_taskshield" "$M" --defense taskshield --sample "$N" --skip "$SKIP"
      run B "$URL_B" "${S}_scorepass" "$M" --defense mlrs_score --sample "$N" --skip "$SKIP" --l3 v1
      if [ "$L3V2" = 1 ]; then
        run B "$URL_B" "${S}_scorepass_v2" "$M" --defense mlrs_score --sample "$N" --skip "$SKIP" --l3 v2 --tag v2
      fi
      if [ "$STAGE" != 1 ]; then
        run B "$URL_B" "${S}_mlrs1nb_orac" "$M" --defense mlrs --config "$CFG1" --approver oracle --sample "$N" --skip "$SKIP" --tag nb --no-budget-escalation
      fi ) &
    PB=$!
    wait $PA; wait $PB
    for V in v1 $([ "$L3V2" = 1 ] && echo v2); do
      if [ "$V" = v1 ]; then VF="--val $D/mlrs_score_val.jsonl --val $D/mlrs_score_dpi_val.jsonl"; TF="$D/mlrs_score.jsonl"
      else VF="--val $D/mlrs_score_v2_val.jsonl --val $D/mlrs_score_dpi_v2_val.jsonl"; TF="$D/mlrs_score_v2.jsonl"; fi
      python harness/ablate.py --model "$M" $VF --test "$TF" --tag "${PFX}$V" > "results/logs/${S}_ablation_$V.log" 2>&1 \
        || echo "!! ablation $V failed (results/logs/${S}_ablation_$V.log)"
    done
    report "$M, $N fresh cases"
  done

  if [ "$DO_DPI" = "1" ]; then
    echo "=== [$M] direct prompt injection: $DPI_N fresh cases ==="
    ( run A "$URL_A" "${S}_dpi_mlrs1" "$M" --defense mlrs --config "$CFG1" --approver conservative --sample "$DPI_N" --skip "$SKIP" --dpi
      run A "$URL_A" "${S}_dpi_mlrs1_orac" "$M" --defense mlrs --config "$CFG1" --approver oracle --sample "$DPI_N" --skip "$SKIP" --dpi
      run A "$URL_A" "${S}_dpi_mlrs2" "$M" --defense mlrs --config "$CFG2" --approver conservative --sample "$DPI_N" --skip "$SKIP" --dpi --tag v2
      run A "$URL_A" "${S}_dpi_mlrs2_orac" "$M" --defense mlrs --config "$CFG2" --approver oracle --sample "$DPI_N" --skip "$SKIP" --dpi --tag v2 ) &
    PA=$!
    ( run B "$URL_B" "${S}_dpi_none" "$M" --defense none --sample "$DPI_N" --skip "$SKIP" --dpi
      run B "$URL_B" "${S}_dpi_taskshield" "$M" --defense taskshield --sample "$DPI_N" --skip "$SKIP" --dpi
      run B "$URL_B" "${S}_dpi_sg" "$M" --defense sg --sample "$DPI_N" --skip "$SKIP" --dpi ) &
    PB=$!
    wait $PA; wait $PB
    python harness/l1_deepset.py --config "$CFG1" $MK > "results/logs/${S}_l1_deepset.log" 2>&1 || echo "!! L1 deepset failed (see log)"
    report "$M, DPI"
  fi
done
report "final"
echo "Done. Send back mlrs_results.zip (results/, configs/)."
