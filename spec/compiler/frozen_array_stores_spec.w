# Stores into typed arrays that are frozen, in place or as a slice of an array
# that is not (lowering/frozen_arrays.w). The error comes from the store that
# hits the frozen array: what precedes it has happened, and a loop that never
# gets there does not raise. scripts/test-frozen-arrays.sh builds this file with
# --release as well and looks at where the tests are.

$failures = 0

-> expect(label, got, want)
  if got.to_s != want.to_s
    << "FAIL [label]: got [got], want [want]"
    $failures = $failures + 1
  nil

# What the block answers, or the error it raises.
-> attempt()
  begin
    return yield
  rescue e: FrozenError
    return "[e.class]: [e.message]"

frozen = "FrozenError: can't modify frozen Array"

-> numbers(n) (i64)
  a = i64[n]
  i = 0 ## i64
  while i < n
    a[i] = i + 1
    i += 1
  a

# --- twins begin ---

-> fill_to(a, n) (i64[] i64) i64
  i = 0 ## i64
  while i < n
    a[i] = 100 + i
    i += 1
  i

-> double_into(src, dst, n) (i64[] i64[] i64) i64
  i = 0 ## i64
  while i < n
    dst[i] = src[i] * 2
    src[i] = 0 if i == 2
    i += 1
  i

-> scale(a, n, k) (f64[] i64 f64) f64
  t = ~0.0 ## f64
  i = 0 ## i64
  while i < n
    a[i] = a[i] * k
    t += a[i]
    i += 1
  t

-> clear_negative(a, n) (i64[] i64) i64
  s = 0 ## i64
  i = 0 ## i64
  while i < n
    a[i] = 0 if a[i] < 0
    s += a[i]
    i += 1
  s

-> reverse_all(a, n) (i64[] i64) i64
  lo = 0 ## i64
  hi = n - 1 ## i64
  while lo < hi
    t = a[lo] ## i64
    a[lo] = a[hi]
    a[hi] = t
    lo += 1
    hi -= 1
  n

-> table(m, w, h) (u8[] i64 i64) i64
  y = 0 ## i64
  while y < h
    x = 0 ## i64
    while x < w
      m[y * w + x] = x + y
      x += 1
    y += 1
  y

# --- twins end ---

# Only the array made here is written to.
-> last_plus_one(a, n) (i64[] i64) i64
  copy = i64[n]
  i = 0 ## i64
  while i < n
    copy[i] = a[i] + 1
    i += 1
  copy[n - 1]

-> swap_ends(a, n) (i64[] i64)
  t = a[0] ## i64
  a[0] = a[n - 1]
  a[n - 1] = t
  nil

-> add_to_first(a, k) (i64[] i64) i64
  a[0] += k
  a[0]

-> fill_and_swap(a, n) (i64[] i64) i64
  i = 0 ## i64
  while i < n
    a[i] = i
    swap_ends(a, n)
    i += 1
  i

-> freeze_midway(a, n) (i64[] i64) i64
  i = 0 ## i64
  while i < n
    a[i] = 7
    a.freeze if i == 1
    i += 1
  i

-> bools(n)
  a = bool[n]
  i = 0
  while i < n
    a[i] = true
    i += 2
  a

+ Holder
  ro :data

  -> new(n)
    @data = i64[n]

  -> set_all(n)
    i = 0
    while i < n
      @data[i] = i * 3
      i += 1
    n

a = numbers(6)
s = a[1..4].freeze
r = attempt() -> fill_to(s, 4)
expect("fill a frozen slice", r, frozen)
expect("nothing written", a, [1, 2, 3, 4, 5, 6])
r = attempt() -> fill_to(a, 6)
expect("fill the original", r, 6)
expect("the slice sees it", s, [101, 102, 103, 104])
r = attempt() -> fill_to(s, 0)
expect("no turn, no store", r, 0)

a = numbers(6)
s = a[0..4].freeze
d = i64[6]
r = attempt() -> double_into(s, d, 5)
expect("raises at the third turn", r, frozen)
expect("two arrays, source kept", a, [1, 2, 3, 4, 5, 6])
expect("two arrays, turns done", d, [2, 4, 6, 0, 0, 0])
r = attempt() -> double_into(d, s, 5)
expect("frozen destination", r, frozen)
r = attempt() -> double_into(a, d, 5)
expect("neither is frozen", r, 5)
expect("third is cleared", a, [1, 2, 0, 4, 5, 6])

f = f64[4]
f[0] = 1.5
f[1] = 2.5
f[2] = 3.5
f[3] = 4.5
g = f[0..2]
r = attempt() -> scale(g, 3, 2)
expect("scale through a slice", r, 15.0)
expect("scaled", f, [3.0, 5.0, 7.0, 4.5])
g.freeze
r = attempt() -> scale(g, 3, 2)
expect("scale a frozen slice", r, frozen)
expect("not scaled", f, [3.0, 5.0, 7.0, 4.5])

a = numbers(6).freeze
r = attempt() -> clear_negative(a, 6)
expect("a store that is not reached", r, 21)
r = attempt() -> last_plus_one(a, 6)
expect("a frozen array is read", r, 7)
r = attempt() -> reverse_all(a, 6)
expect("reverse", r, frozen)
r = attempt() -> swap_ends(a, 6)
expect("swap without a loop", r, frozen)
r = attempt() -> add_to_first(a, 4)
expect("compound assignment", r, frozen)
r = attempt() -> fill_and_swap(a, 6)
expect("a loop with a call", r, frozen)
expect("never changed", a, [1, 2, 3, 4, 5, 6])

a = numbers(6)
r = attempt() -> fill_and_swap(a, 6)
expect("the same, writable", a, [5, 1, 2, 3, 4, 6])
r = attempt() -> freeze_midway(a, 6)
expect("frozen by the loop itself", r, frozen)
expect("until then", a, [7, 7, 2, 3, 4, 6])

m = u8[12]
view = m[4..11].freeze
r = attempt() -> table(m, 4, 3)
expect("nested loops", r, 3)
expect("nested loops, slice", view.sum, 1 + 2 + 3 + 4 + 2 + 3 + 4 + 5)
r = attempt() -> table(view, 4, 2)
expect("nested loops, frozen", r, frozen)

b = bools(5)
expect("bool", b, [true, false, true, false, true])
c = b[0..2].freeze
b[1] = true
expect("bool slice sees it", c, [true, true, true])
r = attempt() -> c[0] = false
expect("frozen bool slice", r, frozen)

h = Holder.new(4)
h.set_all(4)
expect("instance variable", h.data, [0, 3, 6, 9])
h.data.freeze
r = attempt() -> h.set_all(4)
expect("frozen instance variable", r, frozen)

z = numbers(6)
i = 0
while i < 6
  z[i] = z[i] * 2
  i += 1
expect("top level", z, [2, 4, 6, 8, 10, 12])
z.freeze
i = 0
r = attempt() ->
  while i < 6
    i += 1
    z[i] = 9 if i == 3
expect("top level, frozen", r, frozen)
expect("top level, turns done", i, 3)

if $failures > 0
  exit(1)
<< "PASS stores into frozen arrays"
