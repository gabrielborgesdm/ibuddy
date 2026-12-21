#!/usr/bin/env bash
# Builds the search model (ADR 0023): converts EmbeddingGemma 2's text encoder to Core ML and writes it, with its
# tokenizer files, prompts, probe vector and SHA-256 manifest, into Config/SearchModel/ (git-ignored: weights are
# never committed).
#
# Model: google/embeddinggemma-2 (Apache-2.0), downloaded from Hugging Face. Telemetry is off. Needs `uv`.
#
# Usage: scripts/build-search-model.sh [--split] [--force]
#   --split   one Core ML model per sequence length instead of one with enumerated shapes
#   --force   rebuild even when Config/SearchModel/manifest.json exists
#
# Environment:
#   SEARCH_MODEL_OUT      output folder (default Config/SearchModel)
#   SEARCH_MODEL_PYTHON   a Python that already has the pinned packages (skips creating the venv)
#   HF_HOME               where Hugging Face keeps its cache
#   UV_OFFLINE=1          install only from uv's cache
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${SEARCH_MODEL_OUT:-$ROOT/Config/SearchModel}"
VENV="$ROOT/.search-model-venv"
SPLIT=""
FORCE=""
for arg in "$@"; do
  case "$arg" in
    --split) SPLIT="--split" ;;
    --force) FORCE=1 ;;
    *) echo "unknown option: $arg" >&2; exit 64 ;;
  esac
done

if [[ -f "$OUT/manifest.json" && -z "$FORCE" ]]; then
  echo "Already built: $OUT (use --force to rebuild)"
  exit 0
fi

export HF_HUB_DISABLE_TELEMETRY=1
export DO_NOT_TRACK=1

if [[ -n "${SEARCH_MODEL_PYTHON:-}" ]]; then
  PYTHON="$SEARCH_MODEL_PYTHON"
else
  command -v uv >/dev/null || { echo "uv is required: brew install uv" >&2; exit 69; }
  # Pinned: conversion depends on exact torch/coremltools behavior.
  uv venv --python 3.12 --quiet --clear "$VENV"
  uv pip install --quiet --python "$VENV/bin/python" \
    "torch==2.16.0" "coremltools==9.0" "transformers==5.27.1" "sentence-transformers==6.3.0" \
    "huggingface_hub==2.8.0" "numpy==2.5.5" "tokenizers==0.23.3" "safetensors==0.8.0" \
    "torchvision==0.29.2" "pillow==13.0.0" "scipy==1.18.1" "scikit-learn==1.10.0" "sentencepiece==0.2.3"
  PYTHON="$VENV/bin/python"
fi

rm -rf "$OUT"
mkdir -p "$OUT"
"$PYTHON" -I "$ROOT/scripts/search-model/convert.py" --out "$OUT" \
  --fixture-texts "$ROOT/scripts/search-model/tokenizer-fixture-texts.json" $SPLIT

echo "Search model written to $OUT"
echo "Check it: scripts/swift-test.sh Packages/IBuddyKit --filter SearchModelTests"
