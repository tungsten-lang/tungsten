# One dependent transition per iteration. The mask keeps the arithmetic
# in range on both targets. All cases consume the final state.
fn advance_inline(x) (i64) i64
  Tungsten.alwaysinline!
  (x * 1664525 + 1013904223) & 2147483647

fn advance_call(x) (i64) i64
  Tungsten.noinline!
  (x * 1664525 + 1013904223) & 2147483647

-> callback_loop(count, initial, step)
  n = count ## i64
  x = initial ## i64
  i = 0 ## i64
  while i < n
    x = step.call(x) ## i64
    i += 1
  x

# Receiver types are deliberately unknown inside this shared loop.
+ FirstStep
  -> advance(x)
    advance_call(x ## i64)

+ SecondStep
  -> advance(x)
    (advance_call(x ## i64) ^ 37)

-> receiver_loop(count, initial, first, second)
  Tungsten.noinline!
  n = count ## i64
  x = initial ## i64
  i = 0 ## i64
  while i < n
    receiver = (i & 1) == 0 ? first : second
    x = receiver.advance(x) ## i64
    i += 1
  x

-> measure(kind, n, seed) (String i64 i64)
  x = seed ## i64
  i = 0 ## i64
  a = FirstStep.new()
  b = SecondStep.new()
  deltas = i64[8]
  deltas[0] = 17
  deltas[1] = 233
  deltas[2] = 47
  deltas[3] = 313
  deltas[4] = 7
  deltas[5] = 199
  deltas[6] = 139
  deltas[7] = 83
  start = clock()
  if kind == "inline"
    while i < n
      x = advance_inline(x)
      i += 1
  elsif kind == "call"
    while i < n
      x = advance_call(x)
      i += 1
  elsif kind == "callback"
    step = -> (v) advance_inline(v ## i64)
    x = callback_loop(n, seed, step) ## i64
  elsif kind == "capture"
    bias = seed & 1023
    captured = -> (v) advance_inline(v ## i64) ^ bias
    x = callback_loop(n, seed, captured) ## i64
  elsif kind == "closed"
    while i < n
      x = advance_call(x)
      if (i & 1) != 0
        x = x ^ 37
      i += 1
  elsif kind == "table"
    while i < n
      x = (x * 1664525 + deltas[(x >> 15) & 7]) & 2147483647
      i += 1
  elsif kind == "select"
    while i < n
      delta = (x & 65536) == 0 ? 4129 : 131071
      x = (x * 1664525 + delta) & 2147483647
      i += 1
  elsif kind == "dense"
    while i < n
      delta = 0 ## i64
      case (x >> 15) & 7
      when 0
        delta = 17
      when 1
        delta = 233
      when 2
        delta = 47
      when 3
        delta = 313
      when 4
        delta = 7
      when 5
        delta = 199
      when 6
        delta = 139
      else
        delta = 83
      x = (x * 1664525 + delta) & 2147483647
      i += 1
  elsif kind == "sparse"
    while i < n
      delta = 0 ## i64
      case (x >> 15) & 63
      when 0
        delta = 17
      when 7
        delta = 233
      when 12
        delta = 47
      when 23
        delta = 313
      when 37
        delta = 7
      when 45
        delta = 199
      when 61
        delta = 139
      else
        delta = 83
      x = (x * 1664525 + delta) & 2147483647
      i += 1
  elsif kind == "mono"
    x = receiver_loop(n, seed, a, a) ## i64
  elsif kind == "alternating"
    x = receiver_loop(n, seed, a, b) ## i64
  else
    raise "unknown operation"
  elapsed = clock() - start
  << "[((elapsed * ~1000000000.0) ## i64)] [x]"

args = argv()
measure(args[0], args[1].to_i(), args[2].to_i())
