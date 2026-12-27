#!/usr/bin/env bash
# Run every tracked bit spec. `rake spec:bits` calls this.
#
# SPEC_PART=I/N deals the suites out over N runs, such as CI jobs, and runs
# the I-th share (from 1). The N shares together run each suite once.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-"$ROOT/bin/tungsten"}"
COMPILER="$ROOT/bin/tungsten-compiler"
TMP_ROOT="${TUNGSTEN_BIT_SPECS_TMP_ROOT:-${TMPDIR:-/tmp}/tungsten-bit-specs.$$}"
BIT_SPEC_TIMEOUT_SECONDS="${BIT_SPEC_TIMEOUT_SECONDS:-300}"
BIT_SPEC_SHARDS="${BIT_SPEC_SHARDS:-8}"

cleanup() {
  rm -rf "$TMP_ROOT"
}
if [[ "${1:-}" != "--worker" ]]; then
  trap cleanup EXIT
fi

cd "$ROOT"
# Test this checkout's own bits, whatever BIT_HOME or BASH_ENV the shell exports.
unset BASH_ENV
export BIT_HOME="$ROOT/bits"
mkdir -p "$TMP_ROOT/results" "$TMP_ROOT/bin"

run_bounded() {
  # POSIX alarm state survives exec, so this gives macOS and Linux the same
  # per-suite watchdog without depending on GNU `timeout` or Homebrew paths.
  perl -e 'alarm shift; exec @ARGV' "$BIT_SPEC_TIMEOUT_SECONDS" "$@"
}

if [[ ! -x "$COMPILER" ]]; then
  echo "bin/tungsten-compiler is missing; run bin/tungsten build first." >&2
  exit 1
fi

run_one() {
  local job="$1"
  local path="${job%%::*}"
  local shard=""
  local shard_index=""
  local shard_count=""
  local key="${job//\//__}"
  local out="$TMP_ROOT/bin/${key%.w}"
  local log="$TMP_ROOT/results/$key.log"
  local status=0
  local -a spec_env=(TUNGSTEN_INTERPRETED_SPEC=1 TUNGSTEN_SPEC_QUIET=1)

  if [[ "$job" == *::* ]]; then
    shard="${job#*::}"
    shard_index="${shard%/*}"
    shard_count="${shard#*/}"
    spec_env+=("TUNGSTEN_SPEC_SHARD_INDEX=$shard_index")
    spec_env+=("TUNGSTEN_SPEC_SHARD_COUNT=$shard_count")
  fi

  # Argon relies on compiled option-parser lowering, and Hammer exercises a
  # native string-pointer builtin. The remaining ordinary bit suites are
  # language/library contracts and run through the interpreter, avoiding a
  # second native build matrix inside the root correctness gate. (Metaflip's
  # native-only unit tests are compiled all the same: its
  # metaflip_native_shard<N>_spec.w wrappers run here like any other suite
  # and each starts `tungsten spec/<name>_test.w` for the tests of its shard;
  # see bits/tungsten-metaflip/spec/metaflip_unit_harness.w.)
  case "$path" in
    bits/tungsten-satori/spec/*)
      if ! env "${spec_env[@]}" python3 "$ROOT/scripts/run-satori-spec.py" "$path" >"$log" 2>&1; then
        status=1
      fi
      ;;
    bits/tungsten-argon/spec/argon_spec.w|bits/tungsten-hammer/spec/hammer_spec.w|bits/tungsten-drawille/spec/inspection_spec.w)
      if ! run_bounded env TUNGSTEN_INCREMENTAL=0 "$TUNGSTEN" compile "$path" --out "$out" --no-lto >"$log" 2>&1; then
        status=1
      elif ! run_bounded "$out" >>"$log" 2>&1; then
        status=1
      fi
      ;;
    bits/tungsten-spec/spec/smoke_spec.w)
      # The framework smoke suite deliberately contains two failures. It is a
      # negative contract, not a skipped suite: require its nonzero exit and
      # exact accounting before accepting it.
      if run_bounded env "${spec_env[@]}" "$TUNGSTEN" run --interpret "$path" >"$log" 2>&1; then
        echo "FAIL: deliberate-failure smoke suite exited successfully" >>"$log"
        status=1
      elif ! grep -Eq '^8 examples: 6 passed, 2 failed, 1 pending$' "$log" ||
           ! grep -q 'FAILS on unequal ints (deliberate)' "$log" ||
           ! grep -q 'FAILS with a runtime error (deliberate)' "$log"; then
        echo "FAIL: deliberate-failure smoke suite emitted unexpected results" >>"$log"
        status=1
      fi
      ;;
    *)
      if ! run_bounded env "${spec_env[@]}" "$TUNGSTEN" run --interpret "$path" >"$log" 2>&1; then
        status=1
      fi
      ;;
  esac

  if [[ "$status" == "0" ]] &&
     [[ "$path" != "bits/tungsten-spec/spec/smoke_spec.w" ]] &&
     grep -q '^use spec\([[:space:]]\|$\)' "$path" &&
     ! grep -Eq '^[0-9]+ examples(:|,).*0 failed' "$log"; then
    echo "FAIL: spec framework suite emitted no zero-failure summary" >>"$log"
    status=1
  fi
  echo "$status" > "$TMP_ROOT/results/$key.status"
}

if [[ "${1:-}" == "--worker" ]]; then
  run_one "$2"
  exit 0
fi

# Discovery is intentionally based on tracked files. An uncommitted local
# scratch spec must not change the root suite, while a newly committed spec
# must either be a runnable bit suite or one of Carbide's generator fixtures.
#
# A `# spec:` header puts a suite in a lane of scripts/test-specs.sh, which
# finds it by that header wherever it is (scripts/spec-lanes.sh). Those suites
# run there, on the engine the header names, and not a second time here.
lane_specs="$(git grep -l -E '^#[[:space:]]*spec:' -- 'bits/*/spec/*_spec.w' || true)"
ordinary_count=0
lane_count=0
satori_jobs=()
generic_jobs=()
fixture_specs=()
unclassified=()
# These suites contain many independent, compute-heavy examples. Shard them
# across the existing interpreter worker pool so no native compilation is
# needed merely to make their wall time practical.
if (( BIT_SPEC_SHARDS < 1 )); then
  echo "BIT_SPEC_SHARDS must be at least 1" >&2
  exit 1
fi
sharded_specs=(
  bits/tungsten-koala/spec/column_transformer_spec.w
  bits/tungsten-koala/spec/estimator_spec.w
  bits/tungsten-koala/spec/gradient_boosting_spec.w
  bits/tungsten-koala/spec/random_forest_spec.w
)
while IFS= read -r path; do
  if [[ "$path" == bits/tungsten-carbide/lib/bit/blueprints/*/template/spec/*%file_name%*_spec.w ]]; then
    fixture_specs+=("$path")
    continue
  elif [[ "$path" == bits/*/*/*/* ]]; then
    unclassified+=("$path")
    continue
  fi
  ordinary_count=$((ordinary_count + 1))
  case "$path" in
    # The special lane of test-specs.sh runs these, at the end of this script.
    bits/tungsten-wassat/spec/*|bits/tungsten-wrat/spec/*) continue ;;
  esac
  if [[ $'\n'"$lane_specs"$'\n' == *$'\n'"$path"$'\n'* ]]; then
    lane_count=$((lane_count + 1))
  elif [[ "$path" == bits/tungsten-satori/spec/* ]]; then
    satori_jobs+=("$path")
  elif [[ " ${sharded_specs[*]} " == *" $path "* ]]; then
    for ((shard = 0; shard < BIT_SPEC_SHARDS; shard++)); do
      generic_jobs+=("$path::$shard/$BIT_SPEC_SHARDS")
    done
  else
    generic_jobs+=("$path")
  fi
done < <(git ls-files bits | grep -E '/spec/.*_spec\.w$')

if [[ ${#unclassified[@]} -ne 0 ]]; then
  echo "unclassified tracked bit specs:" >&2
  printf '  %s\n' "${unclassified[@]}" >&2
  echo "classify each as a runnable suite or an explicit generator fixture" >&2
  exit 1
fi

# These are templates emitted by Carbide's generators, not executable suites:
# their placeholder names deliberately are not valid Tungsten programs. The
# runnable Carbide specs (including template_spec.w) exercise the corresponding
# bit and generator contracts. Pin the complete fixture set so a new template
# cannot disappear into this classification silently.
if [[ ${#fixture_specs[@]} -ne 18 ]]; then
  echo "expected 18 Carbide blueprint spec fixtures; found ${#fixture_specs[@]}" >&2
  printf '  %s\n' "${fixture_specs[@]}" >&2
  exit 1
fi

part="${SPEC_PART:-1/1}"
if [[ ! "$part" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] || (( BASH_REMATCH[1] > BASH_REMATCH[2] )); then
  echo "SPEC_PART must be I/N with 1 <= I <= N, not $part" >&2
  exit 1
fi
part_index="${BASH_REMATCH[1]}"
part_count="${BASH_REMATCH[2]}"
# Every N-th job from the I-th on, so that neighbours, which tend to cost
# about the same, are spread over the shares.
share_of() {
  local index=0 job
  for job in "$@"; do
    if (( index % part_count == part_index - 1 )); then printf '%s\n' "$job"; fi
    index=$((index + 1))
  done
}
satori_share="$(share_of "${satori_jobs[@]}")"
generic_share="$(share_of "${generic_jobs[@]}")"

jobs="${JOBS:-auto}"
if [[ "$jobs" == "auto" ]]; then
  jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
  (( jobs > 8 )) && jobs=8
  (( jobs < 1 )) && jobs=1
fi

export ROOT TUNGSTEN COMPILER TMP_ROOT BIT_SPEC_TIMEOUT_SECONDS
export TUNGSTEN_BIT_SPECS_TMP_ROOT="$TMP_ROOT"
export -f run_bounded run_one

printf 'bit specs: %d runnable, %d generator fixtures, %d in the lanes of test-specs.sh by their header\n' \
  "$ordinary_count" "${#fixture_specs[@]}" "$lane_count"
[[ "$part_count" == 1 ]] || echo "bit specs: part $part_index of $part_count"
run_jobs() {
  # A worker that dies leaves no status, which the report below calls a failure.
  [[ -z "$2" ]] || printf '%s\n' "$2" | xargs -P "$1" -I{} bash "$0" --worker "{}" || true
}
# Satori's sat tactic runs Wassat. Build this checkout's: a plain `tungsten
# build` makes no bit executables, and one that is installed can be stale.
if [[ -n "$satori_share" && -z "${SATORI_SOLVER:-}" ]]; then
  echo "compile bits/tungsten-wassat/bin/wassat.w for Satori"
  export SATORI_SOLVER="$TMP_ROOT/bin/wassat"
  TUNGSTEN_INCREMENTAL=0 "$TUNGSTEN" compile bits/tungsten-wassat/bin/wassat.w --out "$SATORI_SOLVER" --no-lto >/dev/null ||
    echo "Wassat does not compile; Satori specs that use sat will fail" >&2
fi
# Satori specs run one at a time (scripts/run-satori-spec.py). Give them one
# stream of their own, so that they do not hold every worker while they wait.
run_jobs 1 "$satori_share" &
run_jobs "$(( jobs > 1 ? jobs - 1 : 1 ))" "$generic_share"
wait

failed=0
skipped=0
while IFS= read -r job; do
  [[ -n "$job" ]] || continue
  path="${job%%::*}"
  key="${job//\//__}"
  status="$(cat "$TMP_ROOT/results/$key.status" 2>/dev/null || echo missing)"
  label="$path"
  if [[ "$job" == *::* ]]; then
    shard="${job#*::}"
    label="$path [shard $((${shard%/*} + 1))/${shard#*/}]"
  fi
  if [[ "$status" != "0" ]]; then
    echo "FAIL $label" >&2
    cat "$TMP_ROOT/results/$key.log" >&2 || true
    failed=1
  elif log="$(cat "$TMP_ROOT/results/$key.log")" && [[ "$log" == "SKIP "* && "$log" != *$'\n'* ]]; then
    # All the suite printed is why it cannot run on this machine.
    echo "SKIP $label: ${log#SKIP }"
    skipped=$((skipped + 1))
  else
    echo "PASS $label"
  fi
done <<<"$generic_share
$satori_share"

# A broken shard predicate could make every process green while silently
# dropping or duplicating examples. Pin the aggregate number of executed `it`
# declarations to the source count without hardcoding a manifest that goes
# stale whenever a suite grows. One share of several holds only some shards.
[[ "$part_count" == 1 ]] || sharded_specs=()
for path in ${sharded_specs[@]+"${sharded_specs[@]}"}; do
  expected="$(grep -Ec '^[[:space:]]*it[[:space:]]' "$path")"
  observed=0
  for ((shard = 0; shard < BIT_SPEC_SHARDS; shard++)); do
    job="$path::$shard/$BIT_SPEC_SHARDS"
    key="${job//\//__}"
    count="$(sed -nE 's/^([0-9]+) examples:.*/\1/p' "$TMP_ROOT/results/$key.log" | tail -1)"
    if [[ -z "$count" ]]; then
      echo "FAIL $path [shard $((shard + 1))/$BIT_SPEC_SHARDS] emitted no summary" >&2
      failed=1
      continue
    fi
    observed=$((observed + count))
  done
  if [[ "$observed" -ne "$expected" ]]; then
    echo "FAIL $path shards ran $observed examples; source declares $expected" >&2
    failed=1
  fi
done

# Wassat/Wrat retain the execution-mode split and stronger summary checks in
# the main harness. BIT_SPECS_ONLY prevents any root/core suite duplication.
# They run even when a suite above failed, so one failure never hides another.
if [[ "$part_index" == "$part_count" ]]; then
  BIT_SPECS_ONLY=1 "$ROOT/scripts/test-specs.sh" || failed=1
fi

[[ "$skipped" == 0 ]] || echo "bit specs: $skipped skipped"
if [[ "$failed" -ne 0 ]]; then
  echo "bit specs: FAIL" >&2
  exit 1
fi

echo "bit specs: PASS"
