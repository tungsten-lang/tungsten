# The variable-width path reserves one carry word and normalizes the
# length even when it reuses storage from a previous, longer result.
-> equal_add(a, b)
  left = a ## big
  right = b ## big
  left + right

[5, 7, 9, 15, 17, 23, 24, 25, 26, 31, 32, 33, 63, 64, 65].each ->(words)
  top = 1 << (64 * words)
  high = top >> 64
  full = top - 1
  a = high + 7
  b = high + 13
  raise "carry [words]" if equal_add(full, full) != (top << 1) - 2
  raise "no carry [words]" if equal_add(a, b) != (high << 1) + 20
  raise "carry chain [words]" if equal_add(full, a) != top + high + 6
  raise "opposite signs [words]" if equal_add(a, -b) != -6
  negative = -full
  raise "sign view [words]" if equal_add(-negative, b) != top + high + 12
  raise "operand changed [words]" if full != top - 1 || negative != 1 - top

# Single-word magnitudes can land on a word boundary or split in two.
one = 1 ## big
word = (one << 46) + 17
[63, 64, 65, 81, 82, 127, 128, 1599, 1600, 4096].each ->(bits)
  power = one << bits
  want = power * word
  raise "word shift [bits]" if (word << bits) != want || ((-word) << bits) != -want
  raise "shift round trip [bits]" if (want >> bits) != word
  raise "zero shift [bits]" if (0 << bits) != 0

# Construct the reference using multiplication. Alternate carry and
# no-carry results at pool boundaries and exercise both shift directions.
-> shift_seed(x, n)
  x << n

base = 18446744073709551616 ## big
[1, 2, 3, 7, 15, 31, 63, 64].each ->(words)
  unit = 1 ## big
  i = 0
  while i < words
    unit *= base
    i += 1
  [0, 1, 17, 63].each ->(tail)
    count = 64 * words + tail
    scale = unit * (1 << tail)
    [0, 1, -1, 140737488355327, -140737488355328, 3, -7].each ->(seed)
      shifted = shift_seed(seed, count)
      raise "shift seed [seed] [count]" if shifted != seed * scale
      raise "recover seed [seed] [count]" if shift_seed(shifted, -count) != seed
      raise "reverse count [seed] [count]" if (seed >> -count) != shifted

-> counted(first, finish)
  count = finish ## i64
  acc = 1 << 4096 ## big
  i = first ## i64
  while i < count
    acc += 3
    i += 1
  [acc, i]

-> large_step(finish)
  count = finish ## i64
  acc = 1 << 256 ## big
  i = 0 ## i64
  while i < count
    acc += 70368744177663
    i += 1
  acc

-> sampled(finish)
  count = finish ## i64
  acc = 1 << 256 ## big
  i = 0 ## i64
  history = []
  while i < count
    acc += 1
    history.push(acc)
    i += 1
  history

[-6, -3, -2, 0, 1, 9, 73].each ->(last)
  trips = last > -3 ? last + 3 : 0
  pair = counted(-3, last)
  raise "counted sum [last]" if pair[0] != (one << 4096) + 3 * trips
  raise "final index [last]" if pair[1] != trips - 3

# The third addition no longer fits one positive inline delta.
[0, 1, 2, 3, 7].each ->(n)
  raise "partial overflow [n]" if large_step(n) != (one << 256) + n * 70368744177663
history = sampled(8)
i = 0
while i < 8
  raise "observable update [i]" if history[i] != (one << 256) + i + 1
  i += 1

# Only the private accumulator may transfer ownership to the caller.
# A zero-trip borrowed return must leave the original seed usable.
-> returned_increment(finish)
  Tungsten.noinline!
  count = finish ## i64
  acc = 1 << 4096 ## big
  i = 0 ## i64
  while i < count
    acc += 1
    i += 1
  acc

-> borrowed_increment(seed, finish)
  Tungsten.noinline!
  count = finish ## i64
  acc = seed ## big
  i = 0 ## i64
  while i < count
    acc += 1
    i += 1
  acc

# The fast exit returns the argument. A private sum on the other
# exit cannot make the whole function return an owned temporary.
-> mixed_increment(seed, finish)
  Tungsten.noinline!
  count = finish ## i64
  if count < 0
    return seed
  acc = 1 << 256 ## big
  i = 0 ## i64
  while i < count
    acc += 70368744177663
    i += 1
  acc

# A pending delta above the tagged range forces a heap word on the
# carry path. Its lifetime ends independently of the returned sum.
-> counted_carry(finish)
  count = finish ## i64
  acc = (1 << 256) - 1 ## big
  i = 0 ## i64
  while i < count
    acc += 70368744177663
    i += 1
  acc

seed = (one << 4096) - 1
keep = returned_increment(7)
[-1, 0, 1, 2, 31, 257].each ->(last)
  delta = last > 0 ? last : 0
  raise "returned count [last]" if returned_increment(last) != (one << 4096) + delta
  raise "borrowed carry [last]" if borrowed_increment(seed, last) != seed + delta
  expected = last < 0 ? seed : (one << 256) + last * 70368744177663
  raise "mixed return [last]" if mixed_increment(seed, last) != expected
  raise "counted carry [last]" if counted_carry(last) != (one << 256) - 1 + delta * 70368744177663
  raise "seed reused" if seed != (one << 4096) - 1 || keep != (one << 4096) + 7

<< "PASS variable-width addition and counted increments"
