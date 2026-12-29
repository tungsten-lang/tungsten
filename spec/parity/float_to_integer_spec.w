# A Float or Decimal becomes the integer it holds, however large. A cast to a
# machine width stops at the limits of that width.
<< (~1.0e20).to_i
<< (~-1.0e20).to_i
<< (~9223372036854775808.0).to_i
<< (~1.5e30).to_i + 1
<< (~2.0e9).to_i
<< (~-3.7).to_i
<< (~1.0e20).round
<< (~1.0e20).floor
<< (~1.0e20).ceil
<< (~-2.5).floor
<< (~-2.5).ceil
<< 1.0e20.to_i
<< 123456789012345678901234567890.75.to_i
<< 123456789012345678901234567890.75.ceil
<< -123456789012345678901234567890.75.floor

zero = ~0.0
[zero / zero, ~1.0 / zero, ~-1.0 / zero].each -> (v)
  begin
    << v.to_i
  rescue e: RangeError
    << "[e]"
  begin
    << v.floor
  rescue e: RangeError
    << "[e]"

-> casts(x) (f64)
  a = x ## i64
  b = x ## u64
  "[a] [b]"
<< casts(~1.0e20)
<< casts(~-1.0e20)
<< casts(~-1.5)
<< casts(~1.0e19)
<< casts(zero / zero)
<< casts(~1.0 / zero)
<< casts(~-1.0 / zero)
<< casts(~9223372036854774784.0)

# The sign of a NaN or a zero.
nan = zero / zero
other = -nan
<< nan == nan
<< other == other
<< [nan, other].size
<< ~1.0 / -zero < 0
<< ~1.0 / zero.negate < 0

# A character for every codepoint and only for those. Half a surrogate pair is
# kept as its three bytes.
<< 65.chr + 233.chr + 8364.chr + 128512.chr
<< 0.chr.size
<< 1114111.chr.ord
[55296, 57343].each -> (n)
  << n.chr.bytes.to_a
[-65, 1114112, 1180591620717411303424].each -> (n)
  begin
    << n.chr
  rescue e: RangeError
    << "[e]"
