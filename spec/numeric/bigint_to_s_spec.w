# BigInt#to_s — pins the source shim over the exported w_bigint_to_s
# boundary (IC row 0 retired). The D&C decimal writer and base-N chunk
# loop stay in the runtime; statically :int-typed sites keep the
# compiler's w_int_to_s intercept and print/interpolation paths use
# w_to_s directly, so all three routes must agree.

-> check(name, got, want)
  if got == want
    << "PASS " + name
  else
    << "FAIL " + name + " got " + got.to_s() + " want " + want.to_s()
    exit 1

a = (1 << 100) + 12345
check("decimal", a.to_s(), "1267650600228229401496703217721")
check("negative", (0 - a).to_s(), "-1267650600228229401496703217721")

# Interpolation and explicit to_s must agree (different routes)
check("interp_agrees", "[a]", a.to_s())

# Base conversions
check("hex", (255 + (1 << 64)).to_s(16), "100000000000000ff")
check("bin", (5 + (1 << 65)).to_s(2), "100000000000000000000000000000000000000000000000000000000000000101")
check("b36", ((1 << 80) + 1).to_s(36), "5gv2rma270x9hhj5")

# First use, repeat, precision growth and reuse within a size class.
# The last pair straddles the 31/32-limb boundary.
[380, 380, 505, 380, 597, 598].each ->(places)
  check("first and repeated [places]", ((10 ** places) - 1).to_s(), "9" * places)

# Multi-limb D&C path (round-trip through the string parser)
big = 10 ** 500 + 987654321
check("dnc_roundtrip", big.to_s().to_i, big)
check("dnc_len", big.to_s().size(), 501)

# Check each direction independently at the 64-chunk parser cutoff,
# the 64-limb writer cutoff, and the next two powers in base 10^19.
[1215, 1216, 1233, 1234, 2432, 4864, 9728, 1217].each ->(places)
  power = 10 ** places
  decimal = "1" + ("0" * places)
  padded = "1" + ("0" * (places - 1)) + "7"
  check("power [places]", power.to_s(), decimal)
  check("parse power [places]", decimal.to_i(), power)
  check("nines [places]", (power - 1).to_s(), "9" * places)
  check("internal zeros [places]", (power + 7).to_s(), padded)
  check("negative [places]", ("-" + padded).to_i(), 0 - power - 7)
  check("leading zeros [places]", (("0" * places) + "47").to_i(), 47)

# The two-limb writer can need either two or three decimal groups.
check("two limbs below third group", ((10 ** 38) - 1).to_s(), "9" * 38)
check("two limbs with third group", (10 ** 38).to_s(), "1" + ("0" * 38))
check("two full limbs", ((1 << 128) - 1).to_s(), "340282366920938463463374607431768211455")

# Grow a cached reciprocal, reuse it on a smaller value, and exercise
# both rounding directions at the boundary between the two halves.
[16, 22, 16, 64, 128, 256, 512, 1024, 128].each ->(groups)
  half = 19 * (groups >> 1)
  prefix = half + groups
  top = 10 ** (prefix + half)
  middle = 5 * (10 ** (half - 1))
  head = "1" + ("0" * prefix)
  check("below half [groups]", (top + middle - 1).to_s(), head + "4" + ("9" * (half - 1)))
  check("at half [groups]", (top + middle).to_s(), head + "5" + ("0" * (half - 1)))
  check("above half [groups]", (top + middle + 1).to_s(), head + "5" + ("0" * (half - 2)) + "1")

# One-limb heap values
p1 = (1 << 60) + 7
check("one_limb", p1.to_s(), "1152921504606846983")

<< "bigint_to_s_spec: all checks passed"
