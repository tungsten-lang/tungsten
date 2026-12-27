#!/usr/bin/env bash
# The lanes transformation (compiler/lib/lowering/loop_lanes.w) works only in
# release builds, which the spec suite does not make. Build its two specs with
# --release and check that
#   - every nest of loop_lanes_spec.w gets a kernel, and none of
#     loop_lanes_refused_spec.w does;
#   - both print only PASS lines, the same with the transformation off;
#   - a build with bounds checks, with fast-math or with TUNGSTEN_LOOP_LANES=0
#     has no kernel.
# With clang on every machine, and with Cinder on ARM64. Cinder on x86-64 has no
# whole vectors, so there the builds must have no kernel.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-loop-lanes.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
TAKEN="$ROOT/spec/compiler/loop_lanes_spec.w"
REFUSED="$ROOT/spec/compiler/loop_lanes_refused_spec.w"

# expect_kernels LABEL COUNT FILE FLAGS...
expect_kernels() {
  local label="$1" want="$2" file="$3" got
  shift 3
  TUNGSTEN_LL_PATH="$TMP/ir.ll" "$TUNGSTEN" compile "$file" "$@" --emit-ll --out "$TMP/ir" >/dev/null
  got="$(grep -c '^define .*(ptr %frame) ' "$TMP/ir.ll" || true)"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL $label: $got kernels, expected $want" >&2
    exit 1
  fi
}

kernels="$(sed -n '/^# --- kernels begin/,/^# --- kernels end/p' "$TAKEN" | grep -c '^-> ')"
for backend in clang cinder; do
  export TUNGSTEN_BACKEND="$backend"
  want="$kernels"
  if [[ "$backend" == cinder && "$(uname -m)" != arm64 && "$(uname -m)" != aarch64 ]]; then
    want=0
  fi
  expect_kernels "$backend, taken" "$want" "$TAKEN" --release
  expect_kernels "$backend, refused" 0 "$REFUSED" --release
  expect_kernels "$backend, bounds checks" 0 "$TAKEN"
  expect_kernels "$backend, fast-math" 0 "$TAKEN" --release --fast
  TUNGSTEN_LOOP_LANES=0 expect_kernels "$backend, off" 0 "$TAKEN" --release

  for spec in "$TAKEN" "$REFUSED"; do
    for flags in --release "--release --strict-math"; do
      # shellcheck disable=SC2086
      "$TUNGSTEN" -o "$TMP/on" $flags "$spec" >/dev/null
      # shellcheck disable=SC2086
      TUNGSTEN_LOOP_LANES=0 "$TUNGSTEN" -o "$TMP/off" $flags "$spec" >/dev/null
      "$TMP/on" >"$TMP/on.txt" || { grep FAIL "$TMP/on.txt" >&2; exit 1; }
      "$TMP/off" >"$TMP/off.txt" || { grep FAIL "$TMP/off.txt" >&2; exit 1; }
      cmp "$TMP/on.txt" "$TMP/off.txt"
    done
  done
  echo "PASS loop lanes with $backend ($want nests taken, none of $(grep -c '^check(' "$REFUSED") refusal checks)"
done
