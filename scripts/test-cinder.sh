#!/usr/bin/env bash
# Native Cinder contracts for both the macOS arm64 and Linux x86-64 CI jobs.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/tungsten-cinder.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
fixtures=bits/tungsten-cinder/spec/fixtures
cc=$(bin/commands/toolchain.sh cc)

# Refresh the bit before selecting it as the compiler backend.
bin/cinder info >/dev/null
for backend in --cinder --clang; do
  for spec in bit_count_intrinsics systems_runtime_ergonomics; do
    bin/tungsten "$backend" "spec/compiler/${spec}_spec.w"
  done
done

for level in -O0 -O2 -O3; do
  bin/cinder compile "$level" -c "$fixtures/operations.ll" -o "$work/operations.o"
  "$cc" -O2 -pthread "$fixtures/operations.c" "$work/operations.o" -o "$work/operations"
  "$work/operations"
done

printf '%s\n' '<< "two plus two is [2 + 2]"' > "$work/interpolate.w"
[[ $(CINDER_NO_FAST_W=0 bin/cinder run "$work/interpolate.w") == "two plus two is 4" ]]
printf '%s\n' 'exit(42)' > "$work/exit.w"
status=0
bin/cinder run "$work/exit.w" || status=$?
[[ $status == 42 ]] || { echo "expected exit 42, got $status" >&2; exit 1; }
bin/cinder verify-stages "$fixtures/operations.ll"

cat > "$work/unknown.ll" <<'LLVM'
define i64 @unsupported(i64 %v) {
entry:
  %r = call i64 @llvm.missing.i64(i64 %v)
  ret i64 %r
}
LLVM
for target in arm64-apple-macosx x86_64-unknown-linux-gnu; do
  if bin/cinder compile --target "$target" -c "$work/unknown.ll" -o "$work/bad.o" > "$work/error" 2>&1; then
    echo "$target silently accepted an unknown intrinsic" >&2
    exit 1
  fi
  grep -Fq 'unsupported intrinsic llvm.missing.i64' "$work/error" || { cat "$work/error" >&2; exit 1; }
done
echo "PASS Cinder native operations, backend parity and CLI contracts"
