# Integers: an inline `(x ## i128)` operand gives its operator 128 bits.
#
# Cross-engine parity spec (scripts/parity.sh). The interpreter took a machine
# width only from typed variables, so the product below wrapped at 64 bits and
# its high word read 0.

-> high_word(a, b) (i64 i64) i64
  ((a ## i128) * (b ## i128) >> 64) ## i64

<< "high.small [high_word(3, 5)]"
<< "high.pow [high_word(4611686018427387904, 16)]"
<< "high.max [high_word(9223372036854775807, 9223372036854775807)]"
<< "high.neg [high_word(-9223372036854775807, 9223372036854775807)]"

a = 9223372036854775807
<< "wide.add [(a ## i128) + (a ## i128)]"
<< "wide.sub [(0 - a ## i128) - (a ## i128)]"
<< "wide.mul [(a ## i128) * 4]"
<< "wide.left [(a ## i128) * a]"
<< "wide.u128 [(a ## u128) * (a ## u128) * 4]"
<< "narrow.add [(a ## i64) + 1]"
<< "narrow.u64 [(a ## u64) * 2 + 2]"
