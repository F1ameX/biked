#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .ml-models
model=.ml-models/qwen3-4b-instruct-q4_k_m.gguf
sha=3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597
verify() { printf '%s  %s\n' "$sha" "$1" | shasum -a 256 -c; }
if [[ -f "$model" ]]; then verify "$model"; exit; fi
curl -fL --retry 2 -C - \
    'https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/a06e946bb6b655725eafa393f4a9745d460374c9/Qwen3-4B-Instruct-2507-Q4_K_M.gguf?download=true' \
    -o "$model.part"
verify "$model.part"
mv "$model.part" "$model"
