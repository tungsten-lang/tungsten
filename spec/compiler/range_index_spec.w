# spec: compiled -- the compiler decides whether an index is a range
#
# `a[r]` with a range in `r` (compiler/lib/lowering/range_indices.w). The
# slices themselves are in spec/parity/array_slice_sharing_spec.w.

$failures = 0

-> expect(label, got, want)
  if got.to_s != want.to_s
    << "FAIL [label]: got [got], want [want]"
    $failures = $failures + 1
  nil

-> attempt()
  begin
    return yield
  rescue e
    return e.to_s

-> pick(x, r)
  x[r]

-> tens(n)
  a = i64[n]
  i = 0
  while i < n
    a[i] = i * 10
    i += 1
  a

# The array lives as long as a slice that is cut from it.
-> cut_boxed(r, k)
  a = [k, k + 1, k + 2]
  a[r]

-> cut_known(k)
  a = [k, k + 1, k + 2]
  r = 0..1
  a[r]

r = 0..1
kept = []
i = 0
while i < 3000
  kept.push(cut_boxed(r, i))
  kept.push(cut_known(i))
  i += 1
wrong = 0
i = 0
while i < 3000
  wrong += 1 if kept[2 * i] != [i, i + 1] || kept[2 * i + 1] != [i, i + 1]
  i += 1
expect("slices outlive the variable", wrong, 0)

big = BigArray.new(:i64, 4)
big[1] = 5
r = 1..2
s = big[r]
s[1] = 6
expect("BigArray", s.class, "BigArray")
expect("BigArray, shared", big[2], 6)
expect("BigArray, parameter", pick(big, r).size, 2)
expect("BigArray, number", pick(big, 1), 5)
expect("BigArray, frozen", attempt() -> pick(big.freeze, r).frozen?, true)

# No slices of these, with a literal either.
small = SmallArray.new(:u8, 4)
expect("SmallArray", attempt() -> small[r], attempt() -> small[1..2])
expect("SmallArray, parameter", attempt() -> pick(small, r), attempt() -> small[1..2])
expect("symbol", pick(:hello, r), "el")
expect("range as a key", pick({1..2 => "x"}, r), "x")
expect("range", pick(r, 1), 2)

# A range from a collection is not foreseen, and an element of a typed array is
# a machine number.
a = tens(5)
message = "TypeError: expected an integer as the index of a typed array, got a Range"
[1..2, 600000..600001].each -> (x)
  expect("not foreseen", attempt() -> a[x], message)
expect("foreseen", a[r], "\[10, 20]")
[1, 2].each -> (x)
  expect("number from a collection", a[x], x * 10)

if $failures > 0
  exit(1)
<< "PASS range indices"
