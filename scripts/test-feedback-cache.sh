#!/usr/bin/env bash
# Exercise separate compiler processes, including transitions through errors.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
compiler="${TUNGSTEN:-$root/bin/tungsten-compiler}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tungsten-feedback.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
export TUNGSTEN_CACHE_DIR="$tmp/cache" TUNGSTEN_ROOT="$root" BIT_HOME="$tmp/bits"
export TUNGSTEN_INCREMENTAL=1 TUNGSTEN_FEEDBACK_TRACE=1 TUNGSTEN_FRONTEND_DISK_CACHE_MIN_BYTES=0
cd "$tmp"
fail() { cat result >&2; echo "FAIL: $*" >&2; exit 1; }
expect() {
  local status="$1" text="$2" actual=0
  shift 2
  "$compiler" "$@" >result 2>&1 || actual=$?
  [[ "$status" == "$actual" ]] || fail "$* returned $actual, wanted $status"
  [[ -z "$text" ]] || grep -Fq "$text" result || fail "$* expected '$text'"
}
check() {
  local state="$1"
  shift
  expect 0 "check cache: $state" check --release tests.w "$@"
  grep -qx '200 OK' result || fail 'missing success diagnostic'
}
affected() { expect "$1" "affected: $2" run --affected --release tests.w; }
leaf() { printf '%s\n' '-> adjust(x) (i64) i64' "  x * $1 + $2" >leaf.w; }
leaf 3 100
cat >mid.w <<'W'
use leaf
-> score(x) (i64) i64
  adjust(x)
-> twice(x) (i64) i64
  score(x) * 2
-> independent(x) (i64) i64
  x * 7
W
cat >tests.w <<'W'
use mid
exit(1) if independent(7) != 49
exit(1) if score(7) - score(6) != 3
exit(1) if twice(7) - twice(6) != 6
W
check miss
check hit
snapshot=(cache/check-v1-*.twc)
test -f "${snapshot[0]}" || fail 'missing check record'
printf 'truncated' >"${snapshot[0]}"
check miss
check hit
# Lowering emits declaration warnings on the first check. A hit must
# report exactly the same warnings without running the frontend again.
printf '%s\n' 'use core/os' '<< OS.platform()' >deprecated.w
for state in miss hit; do
  expect 0 "check cache: $state" check --release deprecated.w
  [[ "$(grep -c '^warning: OS is deprecated' result)" == 1 ]] || fail "OS warning on $state"
done
check miss --strict-math
check hit --strict-math
check miss -D A=42
check miss -D A=43
check miss --cpu generic
TUNGSTEN_FREE=0 check miss
TUNGSTEN_CHECK_CACHE=0 check bypass
TUNGSTEN_INCREMENTAL=0 check bypass
check bypass --verbose
cp "$root/data/unit_names.txt" units
TUNGSTEN_UNIT_NAMES="$tmp/units" check miss
TUNGSTEN_UNIT_NAMES="$tmp/units" check hit
echo 'feedbackUnit' >>units
TUNGSTEN_UNIT_NAMES="$tmp/units" check miss
# A different compiler path cannot import the original executable's hit.
cp "$compiler" other
compiler="$tmp/other" check miss
check hit
cp -p leaf.w reference
leaf 3 101
touch -r reference leaf.w
check miss
check hit
printf '%s\n' '-> adjust(x, y) (i64 i64) i64' '  x * y' >leaf.w
expect 1 adjust check --release tests.w
cp result failed
expect 1 adjust check --release tests.w
cmp result failed
mv leaf.w away
expect 1 leaf check --release tests.w
leaf 3 102
check miss
# The previous successful path is still present when it gets shadowed.
mkdir -p bits/leaf/lib
mv leaf.w bits/leaf/lib/
check miss
check hit
# Neither version is modified as the lock changes underneath the loader.
mkdir -p bits/leaf/v1/lib bits/leaf/v2/lib
cp bits/leaf/lib/leaf.w bits/leaf/v1/lib/
cp away bits/leaf/v2/lib/leaf.w
touch Bitfile
echo 'bit "leaf" "v1"' >Bitfile.lock
check miss
check hit
echo 'bit "leaf" "v2"' >Bitfile.lock
expect 1 adjust check --release tests.w
echo 'bit "leaf" "v1"' >Bitfile.lock
check hit
cp away leaf.w
expect 1 adjust check --release tests.w
leaf 3 100
check miss

affected 0 'selected 3/3'
affected 0 'selected 0/3 (unchanged)'
leaf 3 101
check miss
check hit
affected 0 'selected 2/3 guards 2,3'
affected 0 'selected 0/3 (unchanged)'
leaf 4 101
check miss
affected 1 'selected 2/3 guards 2,3'
affected 1 'selected 2/3 guards 2,3'
# Ordinary execution must not see a subset cached as a full binary.
expect 1 '' run --release tests.w
leaf 3 102
affected 0 'selected 2/3 guards 2,3'
snapshot=(cache/affected-v1-*.twc)
test -f "${snapshot[0]}" || fail 'missing test record'
printf 'invalid' >"${snapshot[0]}"
affected 0 'selected 3/3'
sed 's/!= 49/!= 48/' tests.w >edited
mv edited tests.w
affected 1 'selected 1/3 guards 1'
sed 's/!= 48/!= 49/' tests.w >edited
mv edited tests.w
# Signature changed together with its call. Invalidate every guard.
cp away leaf.w
sed 's/adjust(x)/adjust(x, 3)/' mid.w >edited
mv edited mid.w
affected 0 'selected 3/3'
affected 0 'selected 0/3 (unchanged)'
# A raise has two failure blocks. Check selection in a mixed file, and
# ensure a message change invalidates its guard independently.
cat >tests.w <<'W'
use mid
raise "unexpected score" if score(7) != 21
exit(7) if independent(7) != 49
raise "unexpected double" if twice(7) != 42
W
affected 0 'selected 3/3'
sed 's/unexpected score/bad score/' tests.w >edited
mv edited tests.w
affected 0 'selected 1/3 guards 1'
sed 's/!= 42/!= 41/' tests.w >edited
mv edited tests.w
affected 1 'selected 1/3 guards 3'
grep -q 'unexpected double' result || fail 'missing raise diagnostic'
sed 's/!= 41/!= 42/;s/!= 49/!= 48/' tests.w >edited
mv edited tests.w
affected 7 'selected 1/3 guards 2'
sed 's/!= 48/!= 49/' tests.w >edited
mv edited tests.w
# An inferred method, dynamic receiver or top-level effect always runs.
printf '%s\n' '-> opaque(x)' '  x.to_s()' '<< opaque(13)' >>tests.w
affected 0 'running full file'
affected 0 'running full file'
grep -qx 13 result || fail 'skipped dynamic effect'
printf '%s\n' '<< 21' 'exit(1) if read_file("flag") == "fail"' >tests.w
printf pass >flag
affected 0 'running full file'
printf fail >flag
affected 1 'running full file'
expect 1 '21' run --release tests.w
if grep -q 'affected:' result; then fail 'selection leaked into full run'; fi
expect 1 'requires a native run' check --affected tests.w
echo 'feedback cache checks passed'
