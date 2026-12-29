# spec: compiled -- loop-owned BigInts must leave every borrowed value intact
-> step_three(seed, count) (BigInt i64)
  x = seed ## big
  i = 0 ## i64
  while i < count
    x = x + 3
    i += 1
  x

-> keep_history(seed, count) (BigInt i64)
  x = seed ## big
  saved = []
  i = 0 ## i64
  while i < count
    saved.push(x)
    x = x + 3
    i += 1
  saved

one = 1 ## big
top = one << 4096
# The carry occurs after the first iteration, not while borrowing the seed.
seed = top + (one << 64) - 5
before = seed.to_s()
negated = -seed
[0, 1, 2, 3, 97, 30000].each ->(n)
  raise "wrong sum [n]" if step_three(seed, n) != seed + n * 3
  raise "negative [n]" if step_three(negated, n) != negated + n * 3
  raise "seed changed" if seed.to_s() != before || negated != -seed

history = keep_history(seed, 8)
i = 0
while i < 8
  raise "retained value [i]" if history[i] != seed + 3 * i
  i += 1

# Force the one-word dispatcher through its fixed and wide arms,
# including growth, shrinkage and both signed fallbacks.
word = (one << 60) + 11
[1, 2, 3, 4, 5, 6, 7, 8, 9, 16, 65].each ->(n)
  z = one << (64 * n)
  x = z - 1
  y = z + 1
  raise "word carry [n]" if x + word != z + (word - 1)
  raise "word borrow [n]" if y - word != z - (word - 1)
  raise "negative word [n]" if (-y) - word != -(y + word)
  raise "negative left [n]" if (-y) + word != -(y - word)

# The native literal fast path admits steps 1..4095. The neighboring
# cases must retain general addition, including a one-limb carry.
-> literal_step(seed, n) (BigInt i64)
  x = seed ## big
  i = 0 ## i64
  while i < n
    x += 4095
    i += 1
  x

-> general_step(seed, n) (BigInt i64)
  x = seed ## big
  i = 0 ## i64
  while i < n
    x += 4096
    i += 1
  x

[0, 1, 2, 17].each ->(n)
  [top, top - 8190, -top, one, (one << 47) - 2].each ->(input)
    original = input.to_s()
    raise "literal increment [n]" if literal_step(input, n) != input + 4095 * n
    raise "general increment [n]" if general_step(input, n) != input + 4096 * n
    raise "borrowed increment seed" if input.to_s() != original

# A literal that fits i48 twice but not three times requires a tail.
# Check both loop-carried values, including the zero-trip path.
-> counted_range(seed, first, limit) (BigInt i64 i64)
  acc = seed ## big
  i = first ## i64
  while i < limit
    acc += 70368744177663
    i += 1
  [acc, i]

-> observe_count(seed, limit) (BigInt i64)
  acc = seed ## big
  i = 0 ## i64
  sum = 0 ## i64
  while i < limit
    acc += 3
    sum += i
    i += 1
  [acc, sum]

[-7, 0, 4, 8, 9, 10].each ->(limit)
  count = limit > -3 ? limit + 3 : 0
  pair = counted_range(negated, -3, limit)
  raise "bounded delta [limit]" if pair[0] != negated + count * 70368744177663
  raise "final index [limit]" if pair[1] != count - 3
pair = observe_count(seed, 11)
raise "observed iterations" if pair[0] != seed + 33 || pair[1] != 55
raise "range seed changed" if seed.to_s() != before || negated != -seed

# For an unknown receiver the same source must preserve every rounded
# floating addition. At 2^53, adding one four times leaves it unchanged.
-> count_unknown(value, limit)
  acc = value
  n = limit ## i64
  i = 0 ## i64
  while i < n
    acc += 1
    i += 1
  acc

raise "floating increments" if count_unknown(~9007199254740992.0, 4) != ~9007199254740992.0
raise "inline crossing" if count_unknown((one << 47) - 2, 9) != (one << 47) + 7
raise "integer accumulator" if count_unknown(top, 3) != top + 3

# A shift of inline operands handed directly to the accumulator can
# supply private storage. A load or an alias between the shift and loop
# makes the seed observable and must keep it protected.
-> shifted_seed(limit) (i64)
  i = 0 ## i64
  acc = 1 << 1600 ## big
  while i < limit
    acc += 1
    i += 1
  [acc, i]

-> aliased_seed(limit) (i64)
  i = 0 ## i64
  acc = 1 << 1600 ## big
  saved = acc
  while i < limit
    acc += 1
    i += 1
  [acc, saved]

base = one << 1600
[-2, 0, 1, 9, 500000].each ->(limit)
  steps = limit > 0 ? limit : 0
  owned = shifted_seed(limit)
  shared = aliased_seed(limit)
  raise "private seed [limit]" if owned[0] != base + steps || owned[1] != steps
  raise "visible seed [limit]" if shared[0] != base + steps || shared[1] != base

# A carry off the end of a borrowed full-capacity buffer must grow the
# result without changing either polarity of the original.
[2, 4, 8, 16, 25, 32, 64].each ->(words)
  unit = one << (words * 64)
  borrowed = unit - 1
  negative = -borrowed
  raise "seed carry [words]" if step_three(borrowed, 1) != unit + 2
  raise "seed overwritten [words]" if borrowed != unit - 1 || negative != 1 - unit

<< "loop add and word dispatch OK"
