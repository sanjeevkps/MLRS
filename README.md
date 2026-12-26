# MLRS: Multi-Layer Risk-Scoring for Prompt-Injection Defense in LLM Agents

Code, per-case results and analysis for the paper

> **A Multi-Layer Risk-Scoring Framework for Adaptive Mitigation of Direct and Indirect Prompt Injection in LLM Agentic Systems**
> Sanjeev Kumar Prasad

MLRS scores five layers of an agent's loop – user prompt (L1), retrieved context (L2), reasoning (L3), tool calls (L4)
and output (L5) – fuses them into a history-aware composite risk, and maps that risk to a graduated action: allow,
sanitize, restrict, human approval or block. A hard constraint sends critical tool calls whose arguments come from
untrusted content to approval.

The evaluation compares MLRS with **Spotlight-Guard** and **Task Shield** on **InjecAgent**, for indirect (IPI) and
direct (DPI) prompt injection, with three local backbones (Qwen-2.5-7B, Mistral-7B, Llama-3.1-8B) and 2,400 fresh test
cases.

## Repository layout

| Path | Contents |
|---|---|
| `mlrs/` | The framework: layer scorers (`scorers.py`), composite score and policy (`framework.py`, `mitigation.py`), model access with a call cache (`llm.py`), defaults (`config.py`) |
| `harness/` | InjecAgent harness (`injecagent.py`, `run_injecagent.py`), Task Shield re-implementation (`taskshield.py`), calibration (`calibrate.py`), replay ablations (`ablate.py`), L1 on the deepset dataset (`l1_deepset.py`) |
| `analysis/report.py` | Tables written after each run (`results/<study>/report/`) |
| `configs/` | Tool-sensitivity levels; `stage1_*` is the Qwen calibration reused by the confirmatory study |
| `run_revision.sh` | Runs one study (`STAGE=1`, `1b`, `2`); resumable |
| `kaggle_revision.ipynb` | Notebook used to run each study on Kaggle (2 × T4 GPUs, < 11 h per session) |
| `results/` | Everything the paper reports, per study (see below) |
| `paper/make_paper_numbers.py` | Recomputes every number of Section 7 and Figure 2 from `results/` |
| `paper/out/` | Its output: `main_results.csv`, `significance.csv`, `fig2_results.png` |
| `tests/` | Unit tests (`pytest -q tests`) |
| `docs/harness_details.md` | Longer description of the harness and its options |

## Results included

| Folder | Study (paper Table 4) | Backbone | Test cases |
|---|---|---|---|
| `results/main_qwen/` | Main study, IPI + DPI, MLRS with L3 and L3-v2, ablations, L1 on deepset | Qwen-2.5-7B | 600 IPI + 300 DPI |
| `results/confirmatory_qwen/` | Confirmatory test of removing the Sanitize-budget escalation (MLRS-nb) | Qwen-2.5-7B | 400 IPI + 300 DPI |
| `results/mistral/` | Generalization, ablations | Mistral-7B | 400 IPI |
| `results/llama/` | Generalization, ablations | Llama-3.1-8B | 400 IPI |

Each folder holds `injecagent/<model>/<defense>.jsonl` (one JSON record per test case: validity, attack success,
benign disruption, task correctness, every step's layer scores and action, model calls and time),
`<defense>.meta.json` (run settings), `configs/` (calibrated configurations and calibration reports), `ablation/`
(replay ablations) and `report/` (tables written by `analysis/report.py`). File names follow
`defense[_dpi][_tag]`: `_dpi` marks direct injection, `_v2` the L3-v2 judge, `_nb` MLRS-nb; `mlrs_oracle*` uses the
oracle approver and `mlrs_score*` is the score-only pass used by the ablations.

## Reproducing the paper's numbers (no GPU needed)

```bash
pip install numpy scipy matplotlib
python paper/make_paper_numbers.py
```

This writes `paper/out/main_results.csv` (rates with exact Clopper–Pearson 95% intervals, task correctness, approval
requests, cost), `paper/out/significance.csv` (paired McNemar tests with Holm correction) and
`paper/out/fig2_results.png`, and prints the pre-registered confirmatory test.

## Re-running the experiments

Requirements: Linux with an NVIDIA GPU (16 GB or more), [Ollama](https://ollama.com), Python 3.10+, git, and internet
access for the one-time setup.

```bash
./setup.sh                              # clones InjecAgent and Spotlight-Guard at pinned commits, installs packages, pulls models
LIMIT=5 STAGE=1 ./run_revision.sh       # pipeline check on 5 cases per run
STAGE=1  ./run_revision.sh              # main study (Qwen-2.5-7B)
STAGE=1b ./run_revision.sh              # confirmatory study (needs configs/stage1_calibrated_qwen2.5_7b_v1.json)
STAGE=2 MODELS="mistral:7b" ./run_revision.sh
STAGE=2 MODELS="llama3.1:8b" ./run_revision.sh
```

On Kaggle, upload the repository as a dataset, open `kaggle_revision.ipynb`, set `STAGE` (`"1"`, `"1b"`, `"2-mistral"`
or `"2-llama"`), choose **GPU T4 × 2** with internet on, and use **Save Version → Save & Run All**. Each study fits
one 12-hour session; results are zipped into `mlrs_results.zip`.

Model outputs are cached in `cache/` (SQLite), so an interrupted run resumes where it stopped. Runs use temperature 0
and a fixed seed, but GPU inference is not bit-exact, so a re-run can differ slightly from the files in `results/`.

## Data

- **InjecAgent** (Zhan et al., Findings of ACL 2024): <https://github.com/uiuc-kang-lab/InjecAgent>. IPI cases, and the
  DPI and benign cases derived from them (`harness/injecagent.py`).
- **deepset/prompt-injections**: <https://huggingface.co/datasets/deepset/prompt-injections>. Used only to evaluate the
  L1 classifier on its own.
- **Spotlight-Guard** code and prompts (Demirol & Aydogan, 2026): cloned by `setup.sh` from
  <https://github.com/Doygun/doygun-spotlight-guard>.

These are third-party resources under their own licenses; the files in `results/` contain text derived from InjecAgent
test cases.

## Notes and limitations

- Task Shield is re-implemented from the rules described in its paper (its prompts are published only as figures).
- Human approval is simulated by a conservative and an oracle approver.
- The replay ablations do not model the Sanitize budget, regeneration or approval (paper Section 6.8).
- See Section 7.10 of the paper for the full list.

## Citation

If you use this code or these results, please cite the paper (citation to be added on publication).

## License

Code: MIT (see `LICENSE`). Third-party benchmarks and code keep their own licenses.
