# spec: compiled -- typed two-limb square and raw result header
+ BigInt
  -> __spec_square_size
    $size

-> check_square(x) (BigInt)
  a = x ## big
  # Distinct operands take the ordinary multiply route, even when
  # the source and result have a recycled four-limb allocation.
  expected = (a - 1) * (a + 1) + 1
  result = a * a
  raise "square" if result != expected
  size = expected < (1 << 192) ? 3 : 4
  raise "square size" if result.__spec_square_size() != size

one = 1 ## big
mask = (one << 64) - 1
[1, (one << 32) - 1, one << 32, one << 63, mask - 1, mask].each ->(hi)
  [0, 1, one << 63, mask - 1, mask].each ->(lo)
    x = (hi << 64) + lo
    check_square(x)
    check_square(-x)
    raise "changed input" if x != (hi << 64) + lo

state = 0x9e3779b97f4a7c15
4096.times ->(i)
  state = (state * 6364136223846793005 + 1442695040888963407) & mask
  high = ((state ^ (state >> 23)) + i) & mask
  check_square(((high | 1) << 64) + state)
<< "BigInt two-limb square OK"
