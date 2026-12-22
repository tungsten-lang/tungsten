#!/usr/bin/env bash
# The parity spec also has to pass with fusion disabled. Check the IR
# independently so silently falling back to eager calls fails this test.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-method-chain.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

TUNGSTEN_LL_PATH="$TMP/chains.ll" TUNGSTEN_PIPELINE_FUSION=1 \
  "$TUNGSTEN" compile "$ROOT/spec/parity/method_chain_fusion_spec.w" \
  --release --emit-ll --out "$TMP/chains" >/dev/null

# Resolve the public alias to the compiler-generated internal symbol.
for method in chain_counts chain_search chain_constant chain_length; do
  symbol=$(awk -v alias="@\"w:$method\"" '$1 == alias {print $NF}' "$TMP/chains.ll")
  test -n "$symbol" || { echo "Missing $method" >&2; exit 1; }
  awk -v fn="$symbol(" '/^define / && index($0, fn) {show=1} show {print} /^}/ {show=0}' \
    "$TMP/chains.ll" > "$TMP/body"
  loops=1
  case "$method" in
    chain_constant|chain_length) loops=0 ;;
  esac
  if ! grep -q '^define ' "$TMP/body" ||
      grep -Eq '@w_(array_new|array_push|closure_new|method_call)' "$TMP/body" ||
      [[ $(grep -c '^pipe\.hdr\.' "$TMP/body") != "$loops" ]]; then
    echo "Unexpected code for $method" >&2
    cat "$TMP/body" >&2
    exit 1
  fi
  if [[ $method == chain_constant ]] && grep -q ' call ' "$TMP/body"; then
    echo "Literal chain did not fold completely" >&2
    exit 1
  fi
done
echo "Method chain fusion IR passed"
