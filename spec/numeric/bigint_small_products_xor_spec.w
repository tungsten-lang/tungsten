# Full-result checks for fixed-width products and four-limb XOR. Build
# expectations with shifts and subtraction so no product checks itself.
-> check(name, got, want)
  if got != want
    << "FAIL [name]: got [got], expected [want]"
    exit 1

-> check_products(width)
  radix = 1 << width
  hi = radix - 1 ## big
  next_hi = radix - 2 ## big
  lo = 1 << (width - 64) ## big
  # (R - 1)(R - 2) carries through every column, including the last.
  full = (1 << (width + width)) - (radix << 1) - radix + 2
  check("full width", hi * next_hi, full)
  check("reversed", next_hi * hi, full)
  check("two negative views", (-hi) * (-next_hi), full)
  check("opposite signs", hi * (-next_hi), -full)
  short = (1 << (width + width - 128)) + lo
  next_lo = lo + 1 ## big
  check("one fewer limb", lo * next_lo, short)
  check("cross terms", hi * next_lo, (hi << (width - 64)) + hi)
  check("same object", hi * hi, full + hi)
  # A stored negative size and a sign view can each cancel the sign
  # of the other operand. Cover both orders of the one-word dispatcher.
  word = (1 << 55) + 1 ## big
  scaled = (hi << 55) + hi
  negative = 0 - hi ## big
  other_negative = 0 - next_hi ## big
  check("two stored negatives", negative * other_negative, full)
  check("stored and viewed", negative * (-next_hi), full)
  check("viewed and stored", (-hi) * other_negative, full)
  check("negated stored operand", (-negative) * other_negative, -full)
  check("word on right", hi * word, scaled)
  check("word on left", word * hi, scaled)
  check("negative word", (-word) * hi, -scaled)
  check("negative times negative word", negative * (-word), scaled)
  check("restored magnitude", (-negative) * word, scaled)
  # For these widths (2^width - 1) / (2^(width-64) + 1) truncates
  # to 2^64 - 1. The quotient itself requires a heap allocation.
  quotient = (1 << 64) - 1
  check("equal limb counts", hi / next_lo, quotient)
  check("negative divisor view", hi / (-next_lo), -quotient)
  check("negative dividend view", (-hi) / next_lo, -quotient)
  check("two negative operands", negative / (-next_lo), quotient)
  check("equal width below divisor", next_lo / hi, 0)
  check("heap power", (-lo) ** 5, -(1 << (5 * (width - 64))))

check_products(128)
check_products(256)

-> xor_pair(x, y)
  left = x ## big
  right = y ## big
  left ^ right

a = (1 << 255) + (1 << 129) + (1 << 65) + 7 ## big
check("top survives", xor_pair(a, (1 << 193) + 7), a - 7 + (1 << 193))
check("one leading zero", xor_pair(a, (1 << 255) + 7), (1 << 129) + (1 << 65))
check("two leading zeros", xor_pair(a, a - (1 << 65)), 1 << 65)
check("heap boundary", xor_pair(a, a + (1 << 47)), 1 << 47)
check("inline boundary", xor_pair(a, a - 7 + ((1 << 47) - 8)), (1 << 47) - 1)
check("equal values", xor_pair(a, (a + 1) - 1), 0)
check("identity", xor_pair(a, a), 0)
check("negative", xor_pair(a, -a - 1), -1)
check("long left", xor_pair(a, 1 << 129), a - (1 << 129))
check("long right", xor_pair(1 << 129, a), a - (1 << 129))

<< "PASS small BigInt products and four-limb XOR"
