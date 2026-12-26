#!/usr/bin/env bash
# Regenerate core/media/kernels_msl.w: the MSL the compiler emits for the
# `@gpu fn` kernels of core/media/kernels.w, as a string function.
#
#   scripts/gen-media-kernels.sh            write it
#   scripts/gen-media-kernels.sh --check    exit 1 when it is out of date
#
# Programs load only the generated file, so encoding a video neither recompiles
# the kernels nor writes GPU sidecars next to the program.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
target="$root/core/media/kernels_msl.w"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/media-kernels.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

TUNGSTEN_METAL_PATH="$tmp/kernels.metal" TUNGSTEN_GPU_DIALECTS=none \
  "$root/bin/tungsten" -o "$tmp/kernels" "$root/core/media/kernels.w" >/dev/null

{
  cat <<'HEAD'
# core/media/kernels_msl — GENERATED from core/media/kernels.w by
# scripts/gen-media-kernels.sh. Do not edit: change the `@gpu fn` source and
# run the script (its --check mode compares the two).

-> media_kernels_msl
  <<~MSL
HEAD
  # Heredocs interpolate nothing, but keep one indent so the text reads as a body.
  sed -e 's/[[:space:]]*$//' -e '/./s/^/    /' "$tmp/kernels.metal"
  echo "  MSL"
} > "$tmp/kernels_msl.w"

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$tmp/kernels_msl.w" "$target"; then
    echo "core/media/kernels_msl.w is up to date"
  else
    echo "core/media/kernels_msl.w is out of date: run scripts/gen-media-kernels.sh" >&2
    exit 1
  fi
else
  cp "$tmp/kernels_msl.w" "$target"
  echo "wrote core/media/kernels_msl.w"
fi
