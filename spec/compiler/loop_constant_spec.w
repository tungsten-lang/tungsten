# Different signed and unsigned widths, backedges, and a clobbering call
# between uses of the same loop constants.
fn permute_loop_word(v) (i64) i64
  Tungsten.noinline!
  v ^ 9409

-> run_recurrence(n, seed) (i64 i64) i64
  i = 0 ## i64
  x = seed ## i64
  while i < n
    x = (x * 1664525 + 1013904223) & 2147483647
    if (i & 3) == 2
      x = permute_loop_word(x)
    i += 1
  x

[0, 1, 2, 3, 8, 137].each ->(n)
  x = 91
  i = 0
  while i < n
    x = (x * 1664525 + 1013904223) % 2147483648
    x = x ^ 9409 if i % 4 == 2
    i += 1
  raise "loop constant across call" if run_recurrence(n, 91) != x
<< "PASS loop constants"
