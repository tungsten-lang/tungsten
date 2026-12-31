#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TUNGSTEN="$ROOT/bin/tungsten"
VALID="$ROOT/spec/compiler/string_buffer_dynamic_append_spec.w"
TYPED_SIGNATURE_VALID="$ROOT/spec/compiler/small_array_stack_escape_spec.w"
INVALID="$ROOT/spec/cli/check_type_error.w"
INVALID_CAMEL="$ROOT/spec/cli/camel_case_invalid.w"
INVALID_STR_TYPE="$ROOT/spec/cli/str_type_invalid.w"
HINT_OPERATOR_TAIL="$ROOT/spec/cli/type_hint_operator_tail_invalid.w"
INVALID_GPU="$ROOT/spec/cli/gpu_check_missing_hint.w"
MULTI_INVALID_GPU="$ROOT/spec/cli/gpu_check_multiple_errors.w"
UNSUPPORTED_GPU_TYPE="$ROOT/spec/cli/gpu_check_unsupported_type.w"
UNSUPPORTED_CUDA_TYPE="$ROOT/spec/cli/gpu_check_cuda_type.w"
UNSUPPORTED_WGSL_TYPE="$ROOT/spec/cli/gpu_check_wgsl_type.w"
INVALID_SHARED_SHAPE="$ROOT/spec/cli/gpu_check_shared_shape.w"
INVALID_SHARED_BOUNDS="$ROOT/spec/cli/gpu_check_shared_bounds.w"
INVALID_GPU_ADDRESS_SPACE="$ROOT/spec/cli/gpu_check_address_space.w"
VALID_GPU_ADDRESS_SPACE="$ROOT/spec/cli/gpu_check_address_space_valid.w"
INVALID_GPU_ENTRY_ADDRESS_SPACE="$ROOT/spec/cli/gpu_check_entry_address_space.w"
INVALID_SHARED_TOTAL="$ROOT/spec/cli/gpu_check_shared_total.w"
INVALID_WGSL_SHARED_TOTAL="$ROOT/spec/cli/gpu_check_wgsl_shared_total.w"
INVALID_CUDA_SHARED_TOTAL="$ROOT/spec/cli/gpu_check_cuda_shared_total.w"
INVALID_GPU_PARAMETER_BOUNDS="$ROOT/spec/cli/gpu_check_parameter_bounds.w"
UNSUPPORTED_WGSL_SHARED="$ROOT/spec/cli/gpu_check_wgsl_shared_type.w"
VALID_GPU="$ROOT/spec/compiler/gpu_wgsl_emit_spec.w"
CUDA_GPU="$ROOT/spec/compiler/gpu_cuda_tg_reduce_reject_spec.w"
EXIT_7="$ROOT/spec/cli/exit_7.w"
USE_CYCLE_A="$ROOT/spec/cli/use_cycle_a.w"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-cli-contracts.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT INT TERM

"$TUNGSTEN" -c "$VALID" >"$TMP/check-short.out"
grep -qx '200 OK' "$TMP/check-short.out"

"$TUNGSTEN" check "$VALID" >"$TMP/check-command.out"
grep -qx '200 OK' "$TMP/check-command.out"

"$TUNGSTEN" -c "$TYPED_SIGNATURE_VALID" >"$TMP/check-typed-signature.out"
grep -qx '200 OK' "$TMP/check-typed-signature.out"

if "$TUNGSTEN" --check "$INVALID" >"$TMP/check-error.out" 2>&1; then
  printf 'tungsten --check accepted a lowering error\n' >&2
  exit 1
fi
grep -q 'E_LOWER_CTOR_ARITY' "$TMP/check-error.out"

if "$TUNGSTEN" --check "$INVALID_CAMEL" >"$TMP/check-camel-error.out" 2>&1; then
  printf 'tungsten --check accepted a camelCase identifier\n' >&2
  exit 1
fi
grep -q 'E_LEX_INVALID_IDENTIFIER' "$TMP/check-camel-error.out"
grep -q "uppercase ASCII is not valid in identifiers: 'camelCase'" "$TMP/check-camel-error.out"

if "$TUNGSTEN" --check "$INVALID_STR_TYPE" >"$TMP/check-str-type-error.out" 2>&1; then
  printf 'tungsten --check accepted str as a type name\n' >&2
  exit 1
fi
grep -q 'E_PARSE_INVALID_TYPE_NAME' "$TMP/check-str-type-error.out"
grep -q "unknown type 'str'.*type is 'string'" "$TMP/check-str-type-error.out"

if "$TUNGSTEN" --check "$ROOT/spec/cli/fold_zero_division.w" >"$TMP/check-fold.out" 2>&1; then
  printf 'tungsten --check folded a division by zero\n' >&2
  exit 1
fi
grep -q 'cannot fold: division by zero' "$TMP/check-fold.out"

# An undefined name is rejected before the program runs, at the place that reads
# it, with the closest name in scope. The interpreter and the Ruby
# implementation reject the same programs with the same message and place.
# FIXTURE PLACE NAME SUGGESTION
while read -r fixture place name suggestion; do
  path="$ROOT/spec/cli/undefined_name_$fixture.w"
  if "$TUNGSTEN" --check "$path" >"$TMP/undefined.out" 2>&1; then
    printf 'tungsten --check accepted the undefined name in %s\n' "$path" >&2
    exit 1
  fi
  grep -Eq 'explain E_LOWER_(UNDEFINED|INTERPOLATION)_NAME' "$TMP/undefined.out"
  grep -Fq "undefined_name_$fixture.w:$place" "$TMP/undefined.out"
  grep -Eq "^error: Undefined (variable or method|class) '$name'" "$TMP/undefined.out"
  grep -Fxq "help: did you mean '$suggestion'?" "$TMP/undefined.out"
  for engine in --interpret --ruby; do
    if "$TUNGSTEN" run "$engine" "$path" >"$TMP/undefined.out" 2>&1; then
      printf 'tungsten run %s accepted the undefined name in %s\n' "$engine" "$path" >&2
      exit 1
    fi
    grep -Fq "undefined_name_$fixture.w:$place" "$TMP/undefined.out"
    grep -Eq "^error: Undefined (variable or method|class) '$name'" "$TMP/undefined.out"
    grep -Fxq "help: did you mean '$suggestion'?" "$TMP/undefined.out"
  done
done <<'CASES'
operand 6:11 velocty velocity
compare 4:4 totl total
interpolation 4:11 totl total
method 10:8 levle level
class 7:4 Tnak Tank
core_class 4:4 Aray Array
CASES

# An operator after `## T` is hint text; reject it instead of dropping it.
if "$TUNGSTEN" --check "$HINT_OPERATOR_TAIL" >"$TMP/check-hint-tail.out" 2>&1; then
  printf 'tungsten --check accepted an operator after a type hint\n' >&2
  exit 1
fi
grep -q "'- ~0.5' after '## f64' is part of the type hint" "$TMP/check-hint-tail.out"
"$TUNGSTEN" --check -e 'b = ((2 * 3) ## f64) - ~0.5' >"$TMP/check-hint-paren.out"
grep -qx '200 OK' "$TMP/check-hint-paren.out"
"$TUNGSTEN" --check -e 'value = "text" ## string' >"$TMP/check-string-type.out"
grep -qx '200 OK' "$TMP/check-string-type.out"

if "$TUNGSTEN" -c "$INVALID_GPU" >"$TMP/check-gpu-error.out" 2>&1; then
  printf 'tungsten -c accepted an invalid @gpu fn\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-error.out"
grep -q 'gpu_check_missing_hint.w:4:' "$TMP/check-gpu-error.out"
[[ ! -e "${INVALID_GPU%.w}.metal" ]]
[[ ! -e "${INVALID_GPU%.w}.cu" ]]
[[ ! -e "${INVALID_GPU%.w}.wgsl" ]]

TUNGSTEN_GPU_DIALECTS=wgsl "$TUNGSTEN" -c "$VALID_GPU" >"$TMP/check-gpu-valid.out"
grep -qx '200 OK' "$TMP/check-gpu-valid.out"
[[ ! -e "${VALID_GPU%.w}.metal" ]]
[[ ! -e "${VALID_GPU%.w}.cu" ]]
[[ ! -e "${VALID_GPU%.w}.wgsl" ]]

if TUNGSTEN_GPU_DIALECTS=cuda "$TUNGSTEN" -c "$CUDA_GPU" \
    >"$TMP/check-gpu-cuda-error.out" 2>&1; then
  printf 'tungsten -c accepted a CUDA-incompatible @gpu fn\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-cuda-error.out"
grep -q 'tg_sum.*not supported by the CUDA dialect' "$TMP/check-gpu-cuda-error.out"

if TUNGSTEN_GPU_DIALECTS=cuda "$TUNGSTEN" -c "$MULTI_INVALID_GPU" \
    >"$TMP/check-gpu-multiple-error.out" 2>&1; then
  printf 'tungsten -c accepted multiple invalid @gpu functions\n' >&2
  exit 1
fi
grep -q '3 independent @gpu functions failed preflight' "$TMP/check-gpu-multiple-error.out"
grep -q '`missing_input_hint` \[metal\]' "$TMP/check-gpu-multiple-error.out"
grep -q '`unsupported_expression` \[metal\]' "$TMP/check-gpu-multiple-error.out"
grep -q '`cuda_reduction_error` \[cuda\]' "$TMP/check-gpu-multiple-error.out"
[[ ! -e "${MULTI_INVALID_GPU%.w}.metal" ]]
[[ ! -e "${MULTI_INVALID_GPU%.w}.cu" ]]

if "$TUNGSTEN" -c "$UNSUPPORTED_GPU_TYPE" >"$TMP/check-gpu-type-error.out" 2>&1; then
  printf 'tungsten -c accepted an unsupported GPU parameter type\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-type-error.out"
grep -q 'parameter `input` has unsupported type `string`' "$TMP/check-gpu-type-error.out"
grep -q 'gpu_check_unsupported_type.w:4:1' "$TMP/check-gpu-type-error.out"
[[ ! -e "${UNSUPPORTED_GPU_TYPE%.w}.metal" ]]
[[ ! -e "${UNSUPPORTED_GPU_TYPE%.w}.cu" ]]

if TUNGSTEN_GPU_DIALECTS=cuda "$TUNGSTEN" -c "$UNSUPPORTED_CUDA_TYPE" \
    >"$TMP/check-gpu-cuda-type-error.out" 2>&1; then
  printf 'tungsten -c accepted a Metal-only CUDA parameter type\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-cuda-type-error.out"
grep -q 'mat4.*not supported by the CUDA dialect' "$TMP/check-gpu-cuda-type-error.out"
grep -q 'gpu_check_cuda_type.w:5:1' "$TMP/check-gpu-cuda-type-error.out"
[[ ! -e "${UNSUPPORTED_CUDA_TYPE%.w}.metal" ]]
[[ ! -e "${UNSUPPORTED_CUDA_TYPE%.w}.cu" ]]

if TUNGSTEN_GPU_DIALECTS=wgsl "$TUNGSTEN" -c "$UNSUPPORTED_WGSL_TYPE" \
    >"$TMP/check-gpu-wgsl-type-error.out" 2>&1; then
  printf 'tungsten -c silently skipped an unsupported WGSL parameter type\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-wgsl-type-error.out"
grep -q 'f16\[\].*not supported by the WGSL dialect' "$TMP/check-gpu-wgsl-type-error.out"
grep -q 'gpu_check_wgsl_type.w:5:1' "$TMP/check-gpu-wgsl-type-error.out"
[[ ! -e "${UNSUPPORTED_WGSL_TYPE%.w}.metal" ]]
[[ ! -e "${UNSUPPORTED_WGSL_TYPE%.w}.wgsl" ]]

if "$TUNGSTEN" -c "$INVALID_SHARED_SHAPE" \
    >"$TMP/check-gpu-shared-shape-error.out" 2>&1; then
  printf 'tungsten -c accepted a zero-sized GPU workgroup array\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-shared-shape-error.out"
grep -q 'gpu.shared_f32 size must be positive (got 0)' "$TMP/check-gpu-shared-shape-error.out"
grep -q 'gpu_check_shared_shape.w:4:1' "$TMP/check-gpu-shared-shape-error.out"
[[ ! -e "${INVALID_SHARED_SHAPE%.w}.metal" ]]
[[ ! -e "${INVALID_SHARED_SHAPE%.w}.cu" ]]

if "$TUNGSTEN" -c "$INVALID_SHARED_BOUNDS" \
    >"$TMP/check-gpu-shared-bounds-error.out" 2>&1; then
  printf 'tungsten -c accepted an out-of-bounds GPU workgroup access\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-shared-bounds-error.out"
grep -q 'array `tile` literal index 4 is outside 0...4' "$TMP/check-gpu-shared-bounds-error.out"
grep -q 'gpu_check_shared_bounds.w:5:1' "$TMP/check-gpu-shared-bounds-error.out"
[[ ! -e "${INVALID_SHARED_BOUNDS%.w}.metal" ]]
[[ ! -e "${INVALID_SHARED_BOUNDS%.w}.cu" ]]

if "$TUNGSTEN" -c "$INVALID_GPU_ADDRESS_SPACE" \
    >"$TMP/check-gpu-address-space-error.out" 2>&1; then
  printf 'tungsten -c accepted a mismatched GPU helper address space\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-address-space-error.out"
grep -q 'expects device memory, but `tile` is threadgroup memory' "$TMP/check-gpu-address-space-error.out"
grep -q 'gpu_check_address_space.w:10:1' "$TMP/check-gpu-address-space-error.out"
[[ ! -e "${INVALID_GPU_ADDRESS_SPACE%.w}.metal" ]]
[[ ! -e "${INVALID_GPU_ADDRESS_SPACE%.w}.cu" ]]

"$TUNGSTEN" -c "$VALID_GPU_ADDRESS_SPACE" >"$TMP/check-gpu-address-space-valid.out"
grep -qx '200 OK' "$TMP/check-gpu-address-space-valid.out"
[[ ! -e "${VALID_GPU_ADDRESS_SPACE%.w}.metal" ]]
[[ ! -e "${VALID_GPU_ADDRESS_SPACE%.w}.cu" ]]
cp "$VALID_GPU_ADDRESS_SPACE" "$TMP/gpu-address-space-valid.w"
TUNGSTEN_GPU_DIALECTS=cuda "$TUNGSTEN" compile "$TMP/gpu-address-space-valid.w" \
  --out "$TMP/gpu-address-space-valid" >"$TMP/gpu-address-space-build.out"
grep -q 'threadgroup float \*values' "$TMP/gpu-address-space-valid.metal"
grep -q 'thread int \*values' "$TMP/gpu-address-space-valid.metal"
grep -q 'constant uint \*values' "$TMP/gpu-address-space-valid.metal"
grep -q 'const unsigned int \*values' "$TMP/gpu-address-space-valid.cu"

if "$TUNGSTEN" -c "$INVALID_GPU_ENTRY_ADDRESS_SPACE" \
    >"$TMP/check-gpu-entry-address-space-error.out" 2>&1; then
  printf 'tungsten -c accepted a threadgroup entry parameter\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-entry-address-space-error.out"
grep -q 'entry parameter `values` cannot use the `threadgroup` address space' "$TMP/check-gpu-entry-address-space-error.out"

if "$TUNGSTEN" -c "$INVALID_SHARED_TOTAL" \
    >"$TMP/check-gpu-shared-total-error.out" 2>&1; then
  printf 'tungsten -c accepted excessive aggregate GPU workgroup memory\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-shared-total-error.out"
grep -q 'aggregate workgroup memory 36000 bytes exceeds the metal limit of 32768 bytes' "$TMP/check-gpu-shared-total-error.out"
[[ ! -e "${INVALID_SHARED_TOTAL%.w}.metal" ]]
[[ ! -e "${INVALID_SHARED_TOTAL%.w}.cu" ]]

if TUNGSTEN_GPU_DIALECTS=wgsl "$TUNGSTEN" -c "$INVALID_WGSL_SHARED_TOTAL" \
    >"$TMP/check-gpu-wgsl-shared-total-error.out" 2>&1; then
  printf 'tungsten -c accepted excessive WGSL workgroup memory\n' >&2
  exit 1
fi
grep -q 'aggregate workgroup memory 20000 bytes exceeds the wgsl limit of 16384 bytes' "$TMP/check-gpu-wgsl-shared-total-error.out"

if TUNGSTEN_GPU_DIALECTS=cuda "$TUNGSTEN" -c "$INVALID_CUDA_SHARED_TOTAL" \
    >"$TMP/check-gpu-cuda-shared-total-error.out" 2>&1; then
  printf 'tungsten -c accepted excessive CUDA workgroup memory\n' >&2
  exit 1
fi
grep -q 'aggregate workgroup memory 52000 bytes exceeds the cuda limit of 49152 bytes' "$TMP/check-gpu-cuda-shared-total-error.out"

if "$TUNGSTEN" -c "$INVALID_GPU_PARAMETER_BOUNDS" \
    >"$TMP/check-gpu-parameter-bounds-error.out" 2>&1; then
  printf 'tungsten -c accepted a proven out-of-bounds GPU parameter access\n' >&2
  exit 1
fi
grep -q 'array `values` constant-computed index 4 is outside 0...4' "$TMP/check-gpu-parameter-bounds-error.out"

if TUNGSTEN_GPU_DIALECTS=wgsl "$TUNGSTEN" -c "$UNSUPPORTED_WGSL_SHARED" \
    >"$TMP/check-gpu-wgsl-shared-error.out" 2>&1; then
  printf 'tungsten -c accepted i64 WGSL workgroup storage\n' >&2
  exit 1
fi
grep -q 'E_GPU_KERNEL_UNSUPPORTED' "$TMP/check-gpu-wgsl-shared-error.out"
grep -q 'gpu.shared_i64 is not supported by the WGSL dialect' "$TMP/check-gpu-wgsl-shared-error.out"
grep -q 'gpu_check_wgsl_shared_type.w:4:1' "$TMP/check-gpu-wgsl-shared-error.out"
[[ ! -e "${UNSUPPORTED_WGSL_SHARED%.w}.metal" ]]
[[ ! -e "${UNSUPPORTED_WGSL_SHARED%.w}.wgsl" ]]

for spelling in _camelCase @camelCase @@camelCase '$camelCase'; do
  if "$TUNGSTEN" --check -e "$spelling = 1" >"$TMP/check-camel-variant.out" 2>&1; then
    printf 'tungsten --check accepted invalid identifier %s\n' "$spelling" >&2
    exit 1
  fi
  grep -q 'E_LEX_INVALID_IDENTIFIER' "$TMP/check-camel-variant.out"
  grep -Fq "uppercase ASCII is not valid in identifiers: '$spelling'" "$TMP/check-camel-variant.out"
done

set +e
"$TUNGSTEN" run "$EXIT_7" >"$TMP/run.out" 2>&1
run_status=$?
set -e
if [[ "$run_status" -ne 7 ]]; then
  printf 'tungsten run collapsed exit 7 to %s\n' "$run_status" >&2
  cat "$TMP/run.out" >&2
  exit 1
fi

"$TUNGSTEN" explain E_PARSE_UNEXPECTED_TOKEN >"$TMP/explain.out"
grep -q '^E_PARSE_UNEXPECTED_TOKEN$' "$TMP/explain.out"
if "$TUNGSTEN" explain NO_SUCH_CODE >"$TMP/explain-missing.out" 2>&1; then
  printf 'tungsten explain accepted an unknown code\n' >&2
  exit 1
fi

# E_LOAD_CYCLE: two fixtures that `use` each other. The loader must report
# the cycle at the `use` that closes it (use_cycle_b.w:6) instead of
# silently deduplicating the second load and failing later on a missing
# definition. `-c` and `run` share the loader, so both must reject it.
if "$TUNGSTEN" -c "$USE_CYCLE_A" >"$TMP/check-use-cycle.out" 2>&1; then
  printf 'tungsten -c accepted a circular use\n' >&2
  exit 1
fi
grep -q 'E_LOAD_CYCLE' "$TMP/check-use-cycle.out"
grep -q 'circular use: .*use_cycle_a.w -> .*use_cycle_b.w -> .*use_cycle_a.w' "$TMP/check-use-cycle.out"
grep -q 'use_cycle_b.w:6:' "$TMP/check-use-cycle.out"
if "$TUNGSTEN" run "$USE_CYCLE_A" >"$TMP/run-use-cycle.out" 2>&1; then
  printf 'tungsten run accepted a circular use\n' >&2
  exit 1
fi
grep -q 'E_LOAD_CYCLE' "$TMP/run-use-cycle.out"
if "$TUNGSTEN" run --interpret "$USE_CYCLE_A" >"$TMP/interp-use-cycle.out" 2>&1; then
  printf 'tungsten run --interpret accepted a circular use\n' >&2
  exit 1
fi
grep -q 'E_LOAD_CYCLE' "$TMP/interp-use-cycle.out"
"$TUNGSTEN" explain E_LOAD_CYCLE >"$TMP/explain-cycle.out"
grep -q '^E_LOAD_CYCLE$' "$TMP/explain-cycle.out"

"$TUNGSTEN" gpu-bench --help >"$TMP/gpu-bench-help.out"
grep -q '^Usage: tungsten gpu-bench' "$TMP/gpu-bench-help.out"
if "$TUNGSTEN" gpu-bench --backend bogus >"$TMP/gpu-bench-error.out" 2>&1; then
  printf 'tungsten gpu-bench accepted an unknown backend\n' >&2
  exit 1
fi
grep -q "unsupported backend 'bogus'" "$TMP/gpu-bench-error.out"

# `tungsten sandbox` runs a program with the runtime's gate on. The spec checks
# what the program sees; the log says what it tried, one JSON line each.
"$TUNGSTEN" sandbox --log "$TMP/sandbox.log" "$ROOT/spec/core/sandbox_spec.w" >"$TMP/sandbox.out" 2>&1 ||
  { cat "$TMP/sandbox.out" >&2; exit 1; }
grep -Fxq '{"sandbox":"block","op":"system","detail":"true"}' "$TMP/sandbox.log"
grep -Fxq '{"sandbox":"stub","op":"env","detail":"HOME"}' "$TMP/sandbox.log"
set +e
"$TUNGSTEN" sandbox "$EXIT_7" >/dev/null 2>&1
sandbox_status=$?
set -e
if [[ "$sandbox_status" -ne 7 ]]; then
  printf 'tungsten sandbox changed exit 7 to %s\n' "$sandbox_status" >&2
  exit 1
fi

# `-o` takes a path with spaces ("/Volumes/2TB NAS/..."), through the Cinder linker and through clang
# (TUNGSTEN_BACKEND=clang, and every build where bits/tungsten-cinder/bin/cinder is absent): the clang
# link command once took the path unquoted and clang read "/Volumes/2TB" and "NAS/..." as two inputs.
mkdir -p "$TMP/out dir"
for backend in default clang; do
  out="$TMP/out dir/exit 7 $backend"
  if [[ "$backend" == clang ]]; then
    TUNGSTEN_BACKEND=clang TUNGSTEN_LINK_CACHE=0 "$TUNGSTEN" -o "$out" "$EXIT_7" >"$TMP/space-$backend.out" 2>&1
  else
    TUNGSTEN_LINK_CACHE=0 "$TUNGSTEN" -o "$out" "$EXIT_7" >"$TMP/space-$backend.out" 2>&1
  fi
  [[ -x "$out" ]]
  set +e
  "$out"
  space_status=$?
  set -e
  if [[ "$space_status" -ne 7 ]]; then
    printf -- '-o with a space in the path (%s backend): exit %s, expected 7\n' "$backend" "$space_status" >&2
    exit 1
  fi
done

# Every option the help lists exists: the command line must not answer
# "Unknown flag" to one of its own documented options. A value option gets a
# value of the right kind; anything else about the run is not judged here.
printf '<< 1\n' >"$TMP/opt.w"
documented=0
while IFS= read -r option; do
  flag="${option%% *}"
  value=()
  case "$option" in
    *' EXPRESSION') value=('<< 1') ;;
    *' N') value=(1) ;;
    *' CPU') value=(native) ;;
    *' TRIPLE') value=("$("${TUNGSTEN_CC:-clang}" -print-target-triple)") ;;
    *' PATH') printf '<plist version="1.0"><dict/></plist>\n' >"$TMP/Info.plist"; value=("$TMP/Info.plist") ;;
    *' FILE') value=("$TMP/opt-out") ;;
  esac
  source=("$TMP/opt.w")
  case "$flag" in
    -h|'-?'|--help|--version|--copyright|-e|--eval) source=() ;;
    # Profiling is a whole flame run, and --portable belongs to `build`.
    -P|--profile|--portable) continue ;;
  esac
  "$TUNGSTEN" "$flag" ${value[@]+"${value[@]}"} ${source[@]+"${source[@]}"} </dev/null >"$TMP/option.out" 2>&1 || true
  if grep -q '^Unknown flag: ' "$TMP/option.out"; then
    printf 'tungsten --help lists %s, which the command line rejects\n' "$flag" >&2
    exit 1
  fi
  documented=$((documented + 1))
done < <(awk '
  /^OPTIONS$/ { on = 1; next }
  /^[A-Z]/ { on = 0 }
  on && /^    (-|    --)[^ ]/ && !/;/ {
    sub(/^ +/, "")
    n = split($0, spelling, /, */)
    split(spelling[n], last, " ")
    metavar = last[2]
    for (i = 1; i <= n; i++) {
      split(spelling[i], word, " ")
      print word[1] (metavar == "" ? "" : " " metavar)
    }
  }
' "$ROOT/doc/TUNGSTEN.md")
if [[ "$documented" -lt 30 ]]; then
  printf 'read only %s options from doc/TUNGSTEN.md\n' "$documented" >&2
  exit 1
fi

# --ll and the default output are named after the source and go beside it. Only
# the ending of the name is swapped: the folder may have `.w` in its name, and
# a source without the ending must not be overwritten.
mkdir "$TMP/dir.web"
printf '<< "named"\n' >"$TMP/dir.web/a.web.w"
cp "$TMP/dir.web/a.web.w" "$TMP/dir.web/plain"
for source in a.web.w plain; do
  "$TUNGSTEN" compile "$TMP/dir.web/$source" --ll >"$TMP/named.out" 2>&1 ||
    { cat "$TMP/named.out" >&2; exit 1; }
  grep -q '^target datalayout' "$TMP/dir.web/${source%.w}.ll"
  [[ "$("$TMP/dir.web/${source%.w}.wc")" == named ]]
  [[ "$(cat "$TMP/dir.web/$source")" == '<< "named"' ]]
done

# A syntax error exits 1, as the help says.
printf -- '-> f(x\n  x +\n' >"$TMP/syntax.w"
set +e
"$TUNGSTEN" "$TMP/syntax.w" >/dev/null 2>&1
syntax_status=$?
set -e
if [[ "$syntax_status" -ne 1 ]]; then
  printf 'a syntax error exited %s, not the documented 1\n' "$syntax_status" >&2
  exit 1
fi

"$TUNGSTEN" debug --help >"$TMP/debug-help.out"
grep -q '^Usage: tungsten debug' "$TMP/debug-help.out"
set +e
"$TUNGSTEN" debug --run --output "$TMP/debug-exit" "$EXIT_7" \
  >"$TMP/debug-build.out" 2>&1
debug_child_status=$?
set -e
[[ -x "$TMP/debug-exit" ]]
[[ -s "$TMP/debug-exit.sidemap" ]]
if [[ "$(uname -s)" == Darwin ]]; then
  [[ -d "$TMP/debug-exit.dSYM" ]]
fi
# A program this large is compiled in parts, and clang leaves its symbol bundle
# to `tungsten debug`.
"$TUNGSTEN" debug --build-only --output "$TMP/debug-large" \
  "$ROOT/spec/parity/undefined_methods_spec.w" >"$TMP/debug-large.out" 2>&1 ||
  { cat "$TMP/debug-large.out" >&2; exit 1; }
if [[ "$debug_child_status" -ne 7 ]]; then
  printf 'tungsten debug build changed child exit 7 to %s\n' "$debug_child_status" >&2
  exit 1
fi

printf 'CLI check, documented options, GPU preflight, use-cycle, file names, -o path, debug, explain, gpu-bench, and exit-status contracts: ok\n'
