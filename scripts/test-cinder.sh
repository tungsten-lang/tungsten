#!/usr/bin/env bash
# Native Cinder contracts for both the macOS arm64 and Linux x86-64 CI jobs.
set -euo pipefail
cd "$(dirname "$0")/.."
# Test this checkout's own bits, whatever BIT_HOME or BASH_ENV the shell exports.
unset BASH_ENV
export BIT_HOME="$PWD/bits"
work=$(mktemp -d "${TMPDIR:-/tmp}/tungsten-cinder.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
fixtures=bits/tungsten-cinder/spec/fixtures
cc=$(bin/commands/toolchain.sh cc)

# Refresh the bit before selecting it as the compiler backend.
bin/cinder info >/dev/null

# A Cinder-built linker must calculate LC_LOAD_DYLIB sizes correctly.
# The string length reaches align_up via a coalesced PHI inside a loop.
# Checking the producer's own signature misses a malformed child image.
if [[ $(uname -sm) == "Darwin arm64" ]]; then
  bin/tungsten --cinder --release --no-lto -o "$work/self" bits/tungsten-cinder/bin/cinder.w
  cat > "$work/child.ll" <<'IR'
define i32 @main() {
entry:
  ret i32 0
}
IR
  "$work/self" compile -mcpu=native -O3 --no-debug --no-lto "$work/child.ll" -o "$work/child"
  "$work/child"
fi
for backend in --cinder --clang; do
  for spec in bit_count_intrinsics systems_runtime_ergonomics; do
    bin/tungsten "$backend" "spec/compiler/${spec}_spec.w"
  done
done

# Vector instructions compile to what LLVM defines, or not at all.
bin/tungsten bits/tungsten-cinder/spec/vector_ir_spec.w

# Vectors kept in ARM64 registers: encodings, loops without spills, calls.
bin/tungsten bits/tungsten-cinder/spec/vector_regs_spec.w

# Doubles that live across blocks, in functions with calls.
bin/tungsten bits/tungsten-cinder/spec/fp_call_free_spec.w
bin/tungsten bits/tungsten-cinder/spec/int_call_free_spec.w
bin/tungsten bits/tungsten-cinder/spec/loop_entry_spec.w
bin/tungsten bits/tungsten-cinder/spec/array_loop_spec.w
bin/tungsten bits/tungsten-cinder/spec/first_round_spec.w

# Exercise runtime fast paths with the real Tungsten ABI in release builds.
for fixture in loop_reads literal_strings edit_distance short_fp bigint_gcd closed_integer numeric_kernels; do
  for backend in cinder clang; do
    bin/tungsten --release "--$backend" -o "$work/$fixture-$backend" "$fixtures/$fixture.w"
    "$work/$fixture-$backend" > "$work/$fixture-$backend.txt"
  done
  diff -u "$work/$fixture-clang.txt" "$work/$fixture-cinder.txt"
done

# Exercise the embedded kernels even on hosts where BLAS always resolves.
# Use their real argument names and bodies, exposing just the raw i64 ABI.
awk '
  /^fn (__bc_[sd]gemm_row|__fft_gold_(add|sub|mul)|__fft_choose_b_ok|__bdiv_(invert_v4|qr_preinv|udiv_qr_3by2|mod_fold8_step))\(/ {
    sub(/^fn __/, "")
    sub(/\).*/, "")
    gsub(/, /, ", i64 %")
    sub(/\(/, "(i64 %")
    print "define i64 @" $0 ") noinline {"
    body = 1
    next
  }
  body && /^  IR$/ { print "}"; body = 0; next }
  body && /^    / && !/; tungsten:/ { print substr($0, 5) }
  END { print "declare double @llvm.fma.f64(double, double, double)" }
' core/runtime/bridges_compute.w core/runtime/bigint_div_fft_gmp.w > "$work/arithmetic.ll"
bin/cinder compile -O3 --no-lto -c "$work/arithmetic.ll" -o "$work/arithmetic.o"
"$cc" -O3 "$fixtures/arithmetic.c" "$work/arithmetic.o" -lm -o "$work/arithmetic"
"$work/arithmetic" > "$work/arithmetic.txt"
"$cc" -O3 -Wno-override-module "$fixtures/arithmetic.c" "$work/arithmetic.ll" -lm -o "$work/reference"
"$work/reference" > "$work/reference.txt"
diff -u "$work/reference.txt" "$work/arithmetic.txt"

# Check the shortcut thresholds against the exact coefficient test.
awk '/^fn __fft_choose_b_ok\(/,/^  IR$/ { print }
     /^-> __fft_ntt_choose_b\(/,/^$/ { print }' \
  core/runtime/bigint_div_fft_gmp.w > "$work/widths.w"
cat >> "$work/widths.w" <<'WIDTHS'
-> check_width(n) (i64) i64
  b = 24
  while b > 8 && __fft_choose_b_ok((64 * n + b - 1) / b, b) == 0
    b -= 1
  if __fft_ntt_choose_b(n) != b
    exit(1)
  0

check_width(1)
[24576, 94208, 360448, 1376256, 5242889, 19923019, 75498047, 285217023, 1073774592].each ->(cutoff)
  check_width(cutoff - 1)
  check_width(cutoff)
  check_width(cutoff + 1)
WIDTHS
bin/tungsten --release --cinder -o "$work/widths" "$work/widths.w"
"$work/widths"


for level in -O0 -O2 -O3; do
  bin/cinder compile "$level" -c "$fixtures/operations.ll" -o "$work/operations.o"
  "$cc" -O2 -pthread "$fixtures/operations.c" "$work/operations.o" -lm -o "$work/operations"
  "$work/operations"
  if [[ $(uname -m) == arm64 || $(uname -m) == aarch64 ]]; then
    bin/cinder compile "$level" -c "$fixtures/scalar.ll" -o "$work/scalar.o"
    "$cc" -O2 "$fixtures/scalar.c" "$work/scalar.o" -o "$work/scalar"
    "$work/scalar"
  fi
done

printf '%s\n' '<< "two plus two is [2 + 2]"' > "$work/interpolate.w"
[[ $(CINDER_NO_FAST_W=0 bin/cinder run "$work/interpolate.w") == "two plus two is 4" ]]
printf '%s\n' 'exit(42)' > "$work/exit.w"
status=0
bin/cinder run "$work/exit.w" || status=$?
[[ $status == 42 ]] || { echo "expected exit 42, got $status" >&2; exit 1; }
bin/cinder verify-stages "$fixtures/operations.ll"

# Force the executable driver to relink one large module. Keep the padding
# inside a function so it survives LTO without additional machine code.
check_lto_cache() (
  local cinder="$PWD/bits/tungsten-cinder/bin/cinder" expected=0
  export TUNGSTEN_ROOT="$PWD" BIT_HOME="$PWD/bits"
  export TUNGSTEN_CACHE_DIR="$work/cache" TUNGSTEN_SHARD_CACHE=1 CINDER_PROFILE=1
  mkdir -p "$TUNGSTEN_CACHE_DIR"
  write_main() {
    {
      printf '%s\n' "${2:-}" 'define i32 @main() {' 'entry:'
      printf ';%0262144d\n' 0
      printf '%s\n' "$1" '}'
    } > "$work/cache.ll"
  }
  write_main '  ret i32 0'
  compile_one() {
    "$cinder" compile -O3 --lto --no-debug "$@" "$work/cache.ll" -o "$work/prog" 2>"$work/profile" ||
      { cat "$work/profile"; exit 1; }
    local status=0
    "$work/prog" || status=$?
    [[ $status == "$expected" ]]
  }
  expect_miss() {
    if grep -q 'reused LTO object' "$work/profile"; then
      echo "unexpected Cinder object cache hit" >&2
      exit 1
    fi
  }
  compile_one
  expect_miss
  compile_one
  grep -q 'reused LTO object' "$work/profile"
  for file in "$TUNGSTEN_CACHE_DIR"/irshard-cinder-*.bin; do
    [[ -f "$file" ]]
    printf 'damaged' | dd of="$file" conv=notrunc 2>/dev/null
  done
  compile_one
  expect_miss
  compile_one
  grep -q 'reused LTO object' "$work/profile"
  compile_one --frame-pointers
  expect_miss
  TUNGSTEN_SHARD_CACHE=0 compile_one
  expect_miss
  write_main '  ret i32 7'
  expected=7 compile_one
  expect_miss

  # A small module qualifies only when it imports native runtime bodies.
  if [[ $(uname -sm) == "Darwin arm64" ]]; then
    cat > "$work/cache.ll" <<'IR'
declare i64 @w_rt_bigint_from_u64(i64)
declare void @w_value_free(i64)
define i32 @main() {
entry:
  %word = call i64 @w_rt_bigint_from_u64(i64 -1)
  call void @w_value_free(i64 %word)
  ret i32 0
}
IR
    compile_one --fast -mcpu=native
    expect_miss
    compile_one --fast -mcpu=native
    grep -q 'reused LTO object' "$work/profile"
    TUNGSTEN_SHARD_CACHE=0 compile_one --fast -mcpu=native
    expect_miss
    printf '%s\n' 'define i32 @main() {' 'entry:' '  ret i32 0' '}' > "$work/cache.ll"
    compile_one
    compile_one
    expect_miss
  fi

  # A native-only input participates in each link, even on a cache hit.
  write_main '  %v = call i32 @provided()
  ret i32 %v' 'declare i32 @provided()'
  export TUNGSTEN_C_INCLUDES="$work/input.o"
  for expected in 3 9; do
    echo "int provided(void) { return $expected; }" | "$cc" -x c -O3 -c -o "$work/input.o" -
    compile_one
  done
  grep -q 'reused LTO object' "$work/profile"
)
check_lto_cache

# A runtime build failure must not leave unresolved Tungsten symbols to
# the dynamic loader, retry another linker, or pick an unrelated archive.
check_runtime_failure() (
  local cinder="$PWD/bits/tungsten-cinder/bin/cinder"
  export TUNGSTEN_ROOT="$PWD" BIT_HOME="$PWD/bits"
  export TUNGSTEN_BUILD_STORE="$work/empty-store" TUNGSTEN_CACHE_DIR="$work/empty-store/compile"
  unset CINDER_LEGACY_C_RT TUNGSTEN_RUNTIME_ARCHIVE
  mkdir -p "$TUNGSTEN_CACHE_DIR"
  cat > "$work/needs-runtime.ll" <<'LLVM'
declare void @w_preflight()
define i32 @main() {
entry:
  call void @w_preflight()
  ret i32 0
}
LLVM
  cat > "$work/fail-compiler" <<'SH'
#!/bin/sh
echo attempted >> "$TUNGSTEN_BUILD_STORE/attempts"
exit 1
SH
  chmod +x "$work/fail-compiler"
  export TUNGSTEN_COMPILER="$work/fail-compiler"
  "$cinder" compile -c "$work/needs-runtime.ll" -o "$work/needs-runtime.o"
  local out
  for ext in ll o; do
    for mode in auto direct-link system-ld; do
      set --
      if [[ $mode != auto ]]; then set -- "--$mode"; fi
      : > "$TUNGSTEN_BUILD_STORE/attempts"
      out="$work/missing-$ext-$mode"
      if "$cinder" compile "$@" "$work/needs-runtime.$ext" -o "$out" > "$work/error" 2>&1; then
        echo "accepted failed runtime build ($ext, $mode)" >&2
        exit 1
      fi
      grep -Fq 'failed to build native Tungsten runtime archive' "$work/error" || { cat "$work/error" >&2; exit 1; }
      [[ ! -e "$out" && $(cat "$TUNGSTEN_BUILD_STORE/attempts") == attempted ]]
    done
  done

  if "$cinder" compile --runtime "$work/no-runtime.a" "$work/needs-runtime.ll" -o "$work/bad-runtime" > "$work/error" 2>&1; then
    echo "accepted missing runtime override" >&2
    exit 1
  fi
  grep -Fq 'runtime archive not found' "$work/error"
)
check_runtime_failure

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
