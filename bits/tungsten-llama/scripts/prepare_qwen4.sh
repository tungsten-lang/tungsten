#!/bin/sh
# Build a no-copy view of the installed Ollama checkpoint and pack the BPE.
set -eu
cd "$(dirname "$0")/../../.."
root=$PWD
dir=${QWEN4_DIR:-"$HOME/.cache/tungsten/qwen4-35b-a3b-nvfp4"}
ruby scripts/bench/prepare_ollama_mlx.rb qwen4:35b-a3b-nvfp4 "$dir"
tokenizer=$dir/tokenizer-compat/tokenizer.json
if [ ! -f "$tokenizer" ]; then tokenizer=$dir/tokenizer.json; fi
tmp=$(mktemp "$dir/tokenizer.bin.XXXXXXXX")
trap 'rm -f "$tmp"' EXIT
python3 bits/tungsten-llama/scripts/tokenizer_pack.py "$tokenizer" "$tmp"
mv "$tmp" "$dir/tokenizer.json.bin"
mkdir -p bits/tungsten-llama/bin
BIT_HOME="$root/bits" bin/tungsten -o bits/tungsten-llama/bin/llama --release "$root/bits/tungsten-llama/lib/llama.w"
