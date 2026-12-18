# spec: compiled -- tests the native scheduler and recycle cleanup stack
# A fresh goroutine must not inherit the caller's nonzero cleanup capacity
# with its own still-null buffer. Exercise reuse and both directions of
# the swap with cleanup on an explicit non-local return.
-> collect_in_block(value)
  parts = [] ## recycle
  parts.push(value)
  [1].each ->(n)
    return parts[0] + n
  0

out = Channel.new(1)
if collect_in_block(40) != 41
  exit(1)
i = 0
while i < 8
  go ->
    out.send(collect_in_block(41))
  if out.recv() != 42 || collect_in_block(42) != 43
    << "FAIL cleanup stack across goroutines"
    exit(1)
  i += 1
<< "PASS cleanup stack across goroutines"
