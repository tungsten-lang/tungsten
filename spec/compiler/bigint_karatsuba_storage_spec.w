# spec: compiled -- check the native scratch overlap after all three products join
# Build the exact answer from shifts and additions, independently of *.
one = 1 ## big
[16, 19, 20, 21, 24, 25, 26, 31, 32, 33, 36, 47, 48, 49, 63, 64, 65, 511, 512, 513, 639, 640, 641, 1023, 1024, 1025].each ->(limbs)
  bits = 64 * limbs
  high = one << bits
  x = high - 1
  y = high - 3
  expected = (high << bits) - (high << 2) + 3
  raise "all ones [limbs]" if x * y != expected
  raise "sign [limbs]" if (-y) * x != -expected
  # The high half dominates one difference, the low half the other.
  # Both the middle difference product and the final carry matter.
  left = (one << (bits - 1)) + (one << 73) + 17
  right = (one << (bits - 2)) + (one << (bits >> 1)) - 5
  prod = (left << (bits - 2)) + (left << (bits >> 1)) - (left << 2) - left
  raise "opposite signs [limbs]" if left * right != prod
  raise "opposite order [limbs]" if right * left != prod
  raise "like signs [limbs]" if left * y != (left << bits) - (left << 1) - left
  raise "square [limbs]" if x * x != (high << bits) - (high << 1) + 1
  raise "operand changed [limbs]" if x != high - 1 || y != high - 3
# A 20-word split has 10-word leaves. The low 8 multiplier words
# select the block kernel even if either of the final two is 0 or 1.
full = (one << 1280) - 1
base = (one << 1279) + (one << 512) - 1
edge = (one << 64) - 1
[0, 1, edge].each ->(lo)
  [0, 1, edge].each ->(hi)
    y = base + (lo << 512) + (hi << 576)
    expected = (y << 1280) - y
    raise "two-word product tail" if full * y != expected || y * full != expected

# Ten-word differences start with two limbs before the four-limb
# loop. Borrow from limb zero all the way through limb nine. The
# other operand's halves agree down to their least significant word.
borrow = (one << 1279) + 1
equal = (one << 1279) + (one << 641) + (one << 639) + 2
[equal - 1, equal, equal + 1].each ->(other)
  answer = (other << 1279) + other
  raise "split borrow" if borrow * other != answer || other * borrow != answer

# Eight-word leaves also see zero and one multiplier words. Check a
# completely zero low half, powers of two, and a full carry chain.
full16 = (one << 1024) - 1
top16 = one << 1023
[0, 1, one << 448, (one << 512) - 1, top16 >> 512].each ->(low)
  operand = top16 + low
  answer = (operand << 1024) - operand
  raise "eight-word low half" if full16 * operand != answer || operand * full16 != answer
  raise "signed eight-word product" if (-operand) * full16 != -answer

# Four columns held in registers must propagate both carries, even
# with sparse rows, reversed operands and a leading zero in the result.
ones4 = (one << 256) - 1
[4, 5, 8, 15, 16, 17, 24, 25, 32, 65].each ->(words)
  bits = words * 64
  dense = (one << bits) - 1
  sparse = (one << (bits - 1)) + (one << 67) + 1
  [dense, dense - 2, sparse].each ->(value)
    expected = (value << 256) - value
    raise "four columns [words]" if value * ones4 != expected || ones4 * value != expected
    raise "negative four columns" if (-ones4) * value != -expected
    raise "negative right input" if ones4 * (-value) != -expected
    raise "both inputs negative" if (-ones4) * (-value) != expected
  narrow = (one << 192) + (one << 64) + 1
  raise "sparse columns" if dense * narrow != (narrow << bits) - narrow

power = one
i = 0
while i < 5
  power = (power << 256) - power
  i += 1
raise "four-limb fifth power" if ones4 ** 5 != power || (-ones4) ** 5 != -power

<< "Karatsuba storage OK"
