#!/usr/bin/env bash
# An uncaught error prints its message, where it was raised with the source
# around it, and the Tungsten functions on the stack, on stderr, and exits 1.
# The interpreter prints the same message and place, laid out like a compile
# error. Function names come from the executable's symbols: macOS with the clang
# backend only. The place of an error the runtime raises itself (`nil + 1`)
# comes from a table that Cinder writes. --release programs print the message
# alone. TUNGSTEN_BACKENDS picks the backends (default: both).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TUNGSTEN="${TUNGSTEN:-$ROOT/bin/tungsten}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
fail=0

# check NAME FLAGS BACKEND: NAME.w's stderr must equal NAME.want
check() {
  local name=$1 flags=$2 backend=$3 status=0
  # shellcheck disable=SC2086
  TUNGSTEN_BACKEND=$backend "$TUNGSTEN" -o "$name" $flags "$name.w" >build.log 2>&1 || { cat build.log >&2; exit 1; }
  "./$name" >out 2>err || status=$?
  cp "$name.want" want
  if [[ "$flags" == "--release" ]]; then
    head -1 "$name.want" >want
  elif [[ "$backend" == clang && -f "$name.runtime" ]]; then
    { head -1 "$name.want"; grep '^  at ' "$name.want" || true; } >want
  fi
  if [[ "$(uname)" != Darwin || "$backend" != clang ]]; then
    grep -v '^  at ' want >want.places || true
    mv want.places want
  fi
  report "$name ($backend $flags)" "$status"
}

# check_interpreted NAME: the interpreter reports NAME.want, without the calls
check_interpreted() {
  local name=$1 status=0
  "$TUNGSTEN" run --interpret "$name.w" >out 2>err.full || status=$?
  sed -e 's/^error: //' -e '/^$/d' err.full >err
  grep -v '^  at ' "$name.want" >want
  report "$name (interpreted)" "$status"
}

# check_rejected NAME: neither engine starts the program; both say NAME.want
check_rejected() {
  local name=$1 mode status
  for mode in "" "run --interpret"; do
    status=0
    # shellcheck disable=SC2086
    "$TUNGSTEN" $mode "$name.w" >out 2>err.full || status=$?
    sed -e 's/^error: //' -e '/^$/d' -e '/^  explain: /d' err.full >err
    cp "$name.want" want
    report "$name (rejected${mode:+, interpreted})" "$status"
  done
}

report() {
  if [[ $2 != 1 ]] || ! diff want err >&2; then
    echo "uncaught-errors: $1 differs, exit $2" >&2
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
  |
1 | -> third(xs)
2 |   xs[3].size
  |         ^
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
ArgumentError: too low
  --> raised.w:3:5
  |
1 | + Tank
2 |   -> level
3 |     raise ArgumentError.new("too low")
  |     ^
4 |   -> check(list)
5 |     list.each -> (x)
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
ZeroDivisionError: division by zero
  --> divided.w:2:8
  |
1 | -> half(a, i)
2 |   a[i] / 0
  |        ^
  at half (divided.w:1)
  at main (divided.w:1)
W
# not inline: the runtime raises it, and only a Cinder build knows the call
touch divided.runtime

cat >remainder.w <<'W'
-> rest(a, b) (i64 i64) i64
  a % b

rest(3, 0)
W
cat >remainder.want <<'W'
ZeroDivisionError: division by zero
  --> remainder.w:2:5
  |
1 | -> rest(a, b) (i64 i64) i64
2 |   a % b
  |     ^
  at rest (remainder.w:2:5)
  at main (remainder.w:1)
W

# the runtime raises this one: its own place, not the rescued error's
cat >stale.w <<'W'
-> half(a, i)
  a[i] / 0

begin
  raise "earlier"
rescue e
  << "ok"
<< half([1.5, 2.5], 1)
W
touch stale.runtime
cat >stale.want <<'W'
ZeroDivisionError: decimal division by zero
  --> stale.w:2:8
  |
1 | -> half(a, i)
2 |   a[i] / 0
  |        ^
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
  |
1 | -> work
2 |   begin
3 |     raise "stuck"
  |     ^
4 |   ensure
5 |     << "cleanup"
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
touch passed.runtime
cat >passed.want <<'W'
ZeroDivisionError: decimal division by zero
  --> passed.w:2:8
  |
1 | -> half(a, i)
2 |   a[i] / 0
  |        ^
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
touch unnamed.runtime
cat >unnamed.want <<'W'
ZeroDivisionError: decimal division by zero
  --> unnamed.w:2:8
  |
1 | -> half(a, i)
2 |   a[i] / 0
  |        ^
  at half (unnamed.w:1)
  at main (unnamed.w:1)
W

# operands that do not add; the class of the error does not have to be linked
cat >added.w <<'W'
total = nil
<< "start"
<< 2 * (total + 1)
W
touch added.runtime
cat >added.want <<'W'
TypeError: cannot add Nil and Int
  --> added.w:3:15
  |
1 | total = nil
2 | << "start"
3 | << 2 * (total + 1)
  |               ^
  at main (added.w:1)
W

# an expression in a string is at its place in the file, over several lines too
cat >inside.w <<'W'
-> show(x)
  "first é
  row [ x + 1]"

<< "v: [show(nil)]"
W
touch inside.runtime
cat >inside.want <<'W'
TypeError: cannot add Nil and Int
  --> inside.w:3:11
  |
1 | -> show(x)
2 |   "first é
3 |   row [ x + 1]"
  |           ^
  at show (inside.w:1)
  at main (inside.w:1)
W

# a misspelled method
cat >method.w <<'W'
+ Dog
  -> new(@name) ro
  -> bark
    "Woof"
  -> speak
    brak()

<< Dog.new("Rex").speak
W
cat >method.want <<'W'
NoMethodError: undefined method 'brak' for Dog
help: did you mean 'bark'?
  --> method.w:6:5
  |
4 |     "Woof"
5 |   -> speak
6 |     brak()
  |     ^
  at Dog#speak (method.w:6:5)
  at main (method.w:1)
W

# the top-level code of a used file is not in the program's own file
mkdir lib
cat >lib/setup.w <<'W'
base = nil
limit = base + 5
W
cat >used.w <<'W'
use lib/setup
<< limit
W
touch used.runtime
cat >used.want <<'W'
TypeError: cannot add Nil and Int
  --> lib/setup.w:2:14
  |
1 | base = nil
2 | limit = base + 5
  |              ^
  at main (used.w:1)
W

# one array for two parameters: at the call, also in top-level code that runs
# after some of core's
cat >shared.w <<'W'
-> copy(dst, src, n) (f64[] f64[] i64) i64
  i = 0
  while i < n
    dst[i] = src[i]
    i += 1
  0

x = [1]
y = x.first
a = f64[4]
copy(a[1..y + 1], a, 2)
W
touch shared.runtime
cat >shared.want <<'W'
ArgumentError: 'copy' takes separate arrays, but 'dst' and 'src' share memory
   --> shared.w:11:1
   |
 9 | y = x.first
10 | a = f64[4]
11 | copy(a[1..y + 1], a, 2)
   | ^
  at copy (shared.w:1)
  at main (shared.w:1)
W

# errors found before the program runs; a name has no position of its own in
# the tree
cat >class.w <<'W'
+ Point
  -> new(@x, @y) ro

p = Pointt.new(3, 4)
<< p.x
W
cat >class.want <<'W'
Undefined class 'Pointt'
help: did you mean 'Point'?
  --> class.w:4:5
  |
2 |   -> new(@x, @y) ro
3 | 
4 | p = Pointt.new(3, 4)
  |     ^~~~~~
5 | << p.x
W
cat >name.w <<'W'
total = 3
if total > 2
  << "sum: [total] [totl]"
W
cat >name.want <<'W'
Undefined variable or method 'totl'
help: did you mean 'total'?
  --> name.w:3:21
  |
1 | total = 3
2 | if total > 2
3 |   << "sum: [total] [totl]"
  |                     ^~~~
W
cat >function.w <<'W'
-> total(xs)
  xs.sum

<< totl([1, 2])
W
cat >function.want <<'W'
unknown function 'totl'
help: did you mean 'total'?
  --> function.w:4:4
  |
2 |   xs.sum
3 | 
4 | << totl([1, 2])
  |    ^~~~
W
cat >units.w <<'W'
distance = 5 m
<< distance + 3 s
W
cat >units.want <<'W'
cannot add m and s (dimension mismatch)
  --> units.w:2:13
  |
1 | distance = 5 m
2 | << distance + 3 s
  |             ^
W
cat >indent.w <<'W'
x = 5
if x > 3
<< "big"
W
cat >indent.want <<'W'
Expected an indented block after `if`, got `<<`
  --> indent.w:3:1
  |
1 | x = 5
2 | if x > 3
3 | << "big"
  | ^
W
cat >quote.w <<'W'
name = "bob
<< "hi"
<< "there"
W
cat >quote.want <<'W'
Unterminated string
  --> quote.w:1:8
  |
1 | name = "bob
  |        ^
2 | << "hi"
3 | << "there"
W
cat >nofile.want <<'W'
Could not load 'nofile.w' (resolved to 'nofile.w')
W

names="missing raised divided remainder stale passed unnamed ensured added inside shared method used"
for backend in ${TUNGSTEN_BACKENDS:-cinder clang}; do
  for name in $names; do
    check $name "" "$backend"
  done
  for name in missing raised divided remainder stale passed unnamed ensured; do
    check $name "--release --debug" "$backend"
  done
  check missing "--release" "$backend"
  check added "--release" "$backend"
done
for name in $names; do
  check_interpreted $name
done
for name in class name function units indent quote nofile; do
  check_rejected $name
done
(( fail == 0 )) && echo "uncaught errors: ok"
exit $fail
