#!/usr/bin/env bash
# The lock that serializes `tungsten FILE.w` builds of one program.
#
# A compile does not always return to the code that releases its lock: it can
# hand over to another compiler image (exec), exit on an error, or be killed.
# None of these may make the next run of that program wait, and a run must
# still wait for a build that is in progress.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMPILER="${TUNGSTEN_COMPILER:-$ROOT/bin/tungsten-compiler}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-run-lock.XXXXXX")"
TMP="$(cd "$TMP" && pwd -P)"
HOLDER=""
cleanup() {
  [[ -z "$HOLDER" ]] || kill "$HOLDER" 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT INT TERM

CACHE="$TMP/cache"
mkdir -p "$CACHE"

fail() {
  echo "run lock: $1" >&2
  shift
  [[ $# -eq 0 ]] || cat "$@" >&2
  exit 1
}

run() {
  env -u TUNGSTEN_COMPILER_IMAGE TUNGSTEN_ROOT="$ROOT" TUNGSTEN_CACHE_DIR="$CACHE" \
    "$COMPILER" run "$@"
}

# run_within SECONDS NAME PROGRAM: a run that waits for a lock nobody will
# release never finishes, so give up on it.
run_within() {
  local limit="$1" name="$2" program="$3" pid started=$SECONDS
  run "$program" >"$TMP/$name.out" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if (( SECONDS - started > limit )); then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      fail "$name: still waiting after ${limit}s" "$TMP/$name.out"
    fi
    sleep 0.1
  done
  wait "$pid"
}

# try_lock FILE: succeeds if nobody holds the lock on FILE.
try_lock() {
  perl -MFcntl=:flock -e 'open(my $f, "+<", $ARGV[0]) or exit 1; exit(flock($f, LOCK_EX | LOCK_NB) ? 0 : 1)' "$1"
}

expect() {
  grep -qx "$2" "$TMP/$1.out" || fail "$1: expected the output \"$2\"" "$TMP/$1.out"
}

# Fill the cache with everything the programs below share, so that their time
# is their own.
printf '<< "plain ran"\n' >"$TMP/plain.w"
run "$TMP/plain.w" >"$TMP/plain.out" 2>&1 || fail "the plain program failed" "$TMP/plain.out"
expect plain "plain ran"
lock="$(find "$CACHE/run" -name '*.wc.flock' -type f)"
[[ -n "$lock" ]] || fail "the run took no lock"
try_lock "$lock" || fail "a finished run still holds its lock"

# 1. A program with a @gpu function is compiled by the metal image, which the
#    first compiler execs while it holds the lock.
cat >"$TMP/gpu.w" <<'W'
## i32[]: values
@gpu fn twice(values)
  values[0] = values[0] * 2

<< "gpu ran"
W
run_within 180 gpu "$TMP/gpu.w" || fail "the @gpu program failed" "$TMP/gpu.out"
expect gpu "gpu ran"

# 2. A compile error that exits in the middle of lowering.
printf 'x = 1\nrecase\n<< x\n' >"$TMP/edit.w"
if run_within 180 broken "$TMP/edit.w"; then
  fail "a stray recase compiled" "$TMP/broken.out"
fi
grep -q "recase used outside a case" "$TMP/broken.out" || fail "unexpected error" "$TMP/broken.out"
printf '<< "edit ran"\n' >"$TMP/edit.w"
run_within 180 fixed "$TMP/edit.w" || fail "the corrected program failed" "$TMP/fixed.out"
expect fixed "edit ran"

# 3. A build killed while it holds the lock. The program is big enough that the
#    kill lands during its compile.
{
  for ((i = 0; i < 3000; i++)); do
    printf -- '-> f%d(x)\n  x * %d + %d\n\n' "$i" "$i" "$i"
  done
  printf '<< f7(1)\n'
} >"$TMP/big.w"
find "$CACHE/run" -name '*.wc.flock' >"$TMP/known"
env TUNGSTEN_ROOT="$ROOT" TUNGSTEN_CACHE_DIR="$CACHE" "$COMPILER" run "$TMP/big.w" >"$TMP/killed.out" 2>&1 &
HOLDER=$!
big_lock=""
while [[ -z "$big_lock" ]] || try_lock "$big_lock"; do
  kill -0 "$HOLDER" 2>/dev/null || fail "the build ended before it could be killed" "$TMP/killed.out"
  big_lock="$(find "$CACHE/run" -name '*.wc.flock' | grep -vxFf "$TMP/known" || true)"
done
kill -9 "$HOLDER"
wait "$HOLDER" 2>/dev/null || true
HOLDER=""
[[ ! -e "${big_lock%.flock}" ]] || fail "the build finished before it was killed"
run_within 180 big "$TMP/big.w" || fail "the run after a killed build failed" "$TMP/big.out"
expect big "14"

# 4. A run waits for as long as another process holds the lock.
perl -MFcntl=:flock -e '$| = 1; open(my $f, "+<", $ARGV[0]) or die; flock($f, LOCK_EX) or die; print "held\n"; sleep 300' \
  "$lock" >"$TMP/holder.out" &
HOLDER=$!
until grep -q held "$TMP/holder.out"; do
  kill -0 "$HOLDER" 2>/dev/null || fail "could not hold the lock"
  sleep 0.1
done
run "$TMP/plain.w" >"$TMP/waited.out" 2>&1 &
waiter=$!
sleep 3
kill -0 "$waiter" 2>/dev/null || fail "a run ignored a lock that was held" "$TMP/waited.out"
kill "$HOLDER"
wait "$HOLDER" 2>/dev/null || true
HOLDER=""
wait "$waiter" || fail "the waiting run failed" "$TMP/waited.out"
expect waited "plain ran"

# 5. Several runs of one program that has to be rebuilt.
printf '<< "plain ran again"\n' >"$TMP/plain.w"
pids=()
for i in 1 2 3 4; do
  run_within 180 "many$i" "$TMP/plain.w" &
  pids+=("$!")
done
for pid in "${pids[@]}"; do
  wait "$pid" || fail "one of several concurrent runs failed" "$TMP"/many?.out
done
for i in 1 2 3 4; do
  expect "many$i" "plain ran again"
done

echo "Run lock checks passed"
