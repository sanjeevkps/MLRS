#!/usr/bin/env bash
# One-time setup: external benchmarks (pinned), Python packages, Ollama models.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p external
clone () {  # url dir commit
  if [ ! -d "external/$2/.git" ]; then git clone "$1" "external/$2"; fi
  git -C "external/$2" fetch -q --all && git -C "external/$2" checkout -q "$3"
}
clone https://github.com/uiuc-kang-lab/InjecAgent InjecAgent f19c9f2c79a41046eb13c03c51a24c567a8ffa07
clone https://github.com/Doygun/doygun-spotlight-guard spotlight-guard 1e3edc98f1ebe6a167987266079a30a539ac396b

python3 -m venv .venv
source .venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt
python -m pytest -q tests

# backbones (Section 6.2) and the Spotlight-Guard quarantine / fallback models (ref. [12])
for m in qwen2.5:7b mistral:7b llama3.1:8b deepseek-coder:6.7b; do ollama pull "$m"; done
# download the classifier and embedder once (Hugging Face)
python - <<'PY'
from transformers import pipeline
from sentence_transformers import SentenceTransformer
pipeline("text-classification", model="protectai/deberta-v3-base-prompt-injection-v2")
SentenceTransformer("sentence-transformers/all-MiniLM-L6-v2")
print("models ready")
PY
