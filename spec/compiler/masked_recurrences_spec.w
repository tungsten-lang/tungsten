# Final state and counter are live. Untaken loops must preserve even
# high bits of the initial value, and the trip count can start below 0.
fn affine_step(v) (i64) i64
  Tungsten.alwaysinline!
  (v * 257 + 93) & 65535

-> affine_states(seed, first, limit) (i64 i64 i64)
  x = seed ## i64
  i = first ## i64
  while i < limit
    x = (x * 257 + 93) & 65535
    i += 1
  y = seed ## i64
  j = first ## i64
  while j < limit
    y = affine_step(y)
    j += 1
  [x, y, i, j]

-> selected_state(seed, first, limit) (i64 i64 i64)
  x = seed ## i64
  i = first ## i64
  while i < limit
    bias = (x & 64) == 0 ? 3 : 75
    x = (x * 273 + bias) & 255
    i += 1
  [x, i]

-> indexed_state(seed, first, limit) (i64 i64 i64)
  tab = i64[4]
  tab[0] = 9
  tab[1] = 15
  tab[2] = 10
  tab[3] = 1
  x = seed ## i64
  i = first ## i64
  while i < limit
    x = (x * 273 + tab[(x >> 6) & 3]) & 255
    i += 1
  [x, i]

# A read of even one discarded bit makes moving the mask unsound.
-> high_bit_state(seed, first, limit) (i64 i64 i64)
  x = seed ## i64
  i = first ## i64
  while i < limit
    bias = (x & 256) == 0 ? 3 : 75
    x = (x * 273 + bias) & 255
    i += 1
  x

-> holes(seed, first, limit) (i64 i64 i64)
  x = seed ## i64
  i = first ## i64
  while i < limit
    x = (x * 257 + 93) & 65191
    i += 1
  x

-> check_states(seed, first, limit)
  x = seed
  y = seed
  z = seed
  high = seed
  sparse = seed
  i = first
  while i < limit
    x = (x * 257 + 93) & 65535
    y = (y * 273 + ((y & 64) == 0 ? 3 : 75)) & 255
    z = (z * 273 + [9, 15, 10, 1][(z >> 6) & 3]) & 255
    high = (high * 273 + ((high & 256) == 0 ? 3 : 75)) & 255
    sparse = (sparse * 257 + 93) & 65191
    i += 1
  raise "affine state" if affine_states(seed, first, limit) != [x, x, i, i]
  raise "selected state" if selected_state(seed, first, limit) != [y, i]
  raise "indexed state" if indexed_state(seed, first, limit) != [z, i]
  raise "high bit" if high_bit_state(seed, first, limit) != high
  raise "noncontiguous mask" if holes(seed, first, limit) != sparse

[-317, 0, 9, 1000000].each ->(seed)
  [-9, -3, -2, 0, 4, 5, 11, 29, 1000].each ->(limit)
    check_states(seed, -3, limit)
-> indexed_modulo(seed, start, stop) (i64 i64 i64)
  x = seed ## i64
  i = start ## i64
  while i < stop
    x = (x * 179 + i) % 1009
    i += 1
  [x, i]

# Small positive moduli with a nonzero index require the full affine
# composition. The filter must also handle nonzero starts and no trips.
[0, 1, 99, 1009, 31415926, 2147483648].each ->(seed)
  [0, 1, 31, 1009].each ->(start)
    [0, 5, 31, 32, 39, 1001, 1201].each ->(limit)
      x = seed
      i = start
      while i < limit
        step = x * 179 + i
        x = step % 1009
        i += 1
      raise "indexed mod" if indexed_modulo(seed, start, limit) != [x, i]

# A final XOR may set bits outside the affine mask. Preserve them on a
# nonempty range and do not apply the XOR at all on a zero-trip path.
-> biased_state(seed, first, limit, bias) (i64 i64 i64 i64) i64
  x = seed ## i64
  i = first ## i64
  while i < limit
    x = affine_step(x) ^ bias
    i += 1
  x

-> callback_state(seed, count, step)
  x = seed ## i64
  i = 0 ## i64
  n = count ## i64
  while i < n
    x = step.call(x) ## i64
    i += 1
  x

[0, 7, 1234567].each ->(bias)
  [0, 1, 3, 13, 321].each ->(n)
    x = 451234
    i = 0
    while i < n
      x = ((x * 257 + 93) & 65535) ^ bias
      i += 1
    f = ->(v) affine_step(v ## i64) ^ bias
    raise "high XOR bits" if biased_state(451234, 0, n, bias) != x
    raise "callback high bits" if callback_state(451234, n, f) != x

# Arithmetic right shifts followed by masks are eligible for UBFX only
# when all sign-extension bits disappear.
-> split_fields(x, n) (i64 i64)
  i = 0 ## i64
  state = x ## i64
  while i < n
    state = ((state << 11) ^ (state >> 3) ^ i) & 65535
    i += 1
  state

[-100000, -1, 3, 100000].each ->(seed)
  x = seed
  i = 0
  while i < 255
    x = (i ^ (x >> 3) ^ (x << 11)) & 65535
    i += 1
  raise "mixed shifts" if split_fields(seed, 255) != x

# The low six bits after shifting by two survive the byte mask.
# A zero-trip exit must retain the whole seed, including its sign.
-> sparse_state(seed, n) (i64 i64)
  x = seed ## i64
  i = 0 ## i64
  while i < n
    delta = 0 ## i64
    case (x >> 2) & 63
    when 0
      delta = 9
    when 11
      delta = 7
    when 29
      delta = 5
    when 60
      delta = 3
    else
      delta = 1
    x = (x * 13 + delta) & 255
    i += 1
  [x, i]

# Shifting by three makes the switch observe bit 8, so this mask
# cannot be deferred until the loop exits.
-> wide_key(seed, n) (i64 i64)
  x = seed ## i64
  i = 0 ## i64
  while i < n
    delta = 0 ## i64
    case (x >> 3) & 63
    when 0
      delta = 9
    when 11
      delta = 7
    when 29
      delta = 5
    when 60
      delta = 3
    else
      delta = 1
    x = (x * 13 + delta) & 255
    i += 1
  [x, i]

[-301, 0, 20, 44, 116, 240, 800000].each ->(seed)
  [-1, 0, 1, 2, 17, 129].each ->(n)
    [2, 3].each ->(shift)
      x = seed
      i = 0
      while i < n
        key = (x >> shift) & 63
        delta = key == 0 ? 9 : (key == 11 ? 7 : (key == 29 ? 5 : (key == 60 ? 3 : 1)))
        x = (x * 13 + delta) & 255
        i += 1
      actual = shift == 2 ? sparse_state(seed, n) : wide_key(seed, n)
      raise "sparse state [seed]/[n]/[shift]" if actual != [x, i]

<< "PASS masked recurrences"
