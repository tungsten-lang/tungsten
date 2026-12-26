#!/usr/bin/env bash
# An uncaught error prints its message, where it was raised, and the Tungsten
# functions on the stack, on stderr, and exits 1. Function names come from the
# executable's symbols: macOS with the clang backend only. --release programs
# print the message alone. TUNGSTEN_BACKENDS picks the backends (default clang).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
fail=0

# check NAME FLAGS: NAME.w's stderr must equal NAME.want
check() {
  local name=$1 flags=$2 backend=$3 status=0
  # shellcheck disable=SC2086
  TUNGSTEN_BACKEND=$backend "$TUNGSTEN" -o "$name" $flags "$name.w" >build.log 2>&1 || { cat build.log >&2; exit 1; }
  "./$name" >out 2>err || status=$?
  cp "$name.want" want
  [[ "$flags" == "--release" ]] && head -1 "$name.want" >want
  if [[ "$(uname)" != Darwin || "$backend" != clang ]]; then
    grep -v '^  at ' want >want.places || true
    mv want.places want
  fi
  if [[ $status != 1 ]] || ! diff want err >&2; then
    echo "uncaught-errors: $name ($backend $flags) differs, exit $status" >&2
    fail=1
  fi
}

cat >missing.w <<'W'
-> third(xs)
  xs[3].size

-> second(n)
  third([n])

second(1)
W
cat >missing.want <<'W'
NoMethodError: undefined method 'size' for Nil
  --> missing.w:2:9
  at third (missing.w:2:9)
  at second (missing.w:4)
  at main (missing.w:1)
W

# raised in a method, through a block; an error rescued before leaves no trace
cat >raised.w <<'W'
+ Tank
  -> level
    raise ArgumentError.new("too low")
  -> check(list)
    list.each -> (x)
      level

begin
  raise "earlier"
rescue e
  << "ok"
Tank.new.check([1, 2])
W
cat >raised.want <<'W'
too low
  --> raised.w:3:5
  at Tank#level (raised.w:3:5)
  at Tank#check (raised.w)
  at Tank#check (raised.w:4)
  at main (raised.w:1)
W

# an integer division by zero names its place, compiled inline or not
cat >divided.w <<'W'
-> half(a, i)
  a[i] / 0

begin
  raise "earlier"
rescue e
  << "ok"
<< half([1, 2], 1)
W
cat >divided.want <<'W'
division by zero
  --> divided.w:2:8
  at half (divided.w:2:8)
  at main (divided.w:1)
W

cat >remainder.w <<'W'
-> rest(a, b) (i64 i64) i64
  a % b

rest(3, 0)
W
cat >remainder.want <<'W'
ZeroDivisionError: division by zero
  --> remainder.w:2:5
  at rest (remainder.w:2:5)
  at main (remainder.w:1)
W

# the runtime raises this one, without a place: not the rescued error's, and
# not the place a zero divisor sets for an integer dividend
cat >stale.w <<'W'
-> half(a, i)
  a[i] / 0

begin
  raise "earlier"
rescue e
  << "ok"
<< half([1.5, 2.5], 1)
W
cat >stale.want <<'W'
decimal division by zero
  at half (stale.w:1)
  at main (stale.w:1)
W

# an ensure block raises the error again: the place is still the first one
cat >ensured.w <<'W'
-> work
  begin
    raise "stuck"
  ensure
    << "cleanup"

work
W
cat >ensured.want <<'W'
stuck
  --> ensured.w:3:5
  at work (ensured.w:3:5)
  at main (ensured.w:1)
W

# the same when a typed rescue that does not match raises it again
cat >passed.w <<'W'
-> half(a, i)
  a[i] / 0

-> guarded
  begin
    half([1.5, 2.5], 1)
  rescue e: KeyError
    "not this one"

begin
  raise "earlier"
rescue e
  << "ok"
<< guarded
W
cat >passed.want <<'W'
decimal division by zero
  at guarded (passed.w:4)
  at main (passed.w:1)
W

# the same when the rescue does not name the error (the runtime then drops it)
cat >unnamed.w <<'W'
-> half(a, i)
  a[i] / 0

begin
  raise "earlier"
rescue
  << "ok"
<< half([1.5, 2.5], 1)
W
cat >unnamed.want <<'W'
decimal division by zero
  at half (unnamed.w:1)
  at main (unnamed.w:1)
W

for backend in ${TUNGSTEN_BACKENDS:-clang}; do
  for name in missing raised divided remainder stale passed unnamed ensured; do
    check $name "" "$backend"
    check $name "--release --debug" "$backend"
  done
  check missing "--release" "$backend"
done
(( fail == 0 )) && echo "uncaught errors: ok"
exit $fail
