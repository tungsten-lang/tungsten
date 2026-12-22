# spec: compiled
# The boxing bridge itself takes a raw i128. Check the high word using a
# decimal comparison outside the wide-integer path, including negative input.
-> check_wide(label, value, expected)
  if value.to_s() != expected
    << "FAIL [label] [value] expected [expected]"
    exit(1)
  << "PASS [label]"

-> next_signed(x) (i128) i128
  x + 1

-> next_unsigned(x) (u128) u128
  x + 1

check_wide("signed low word", next_signed(182 ## i128), "183")
check_wide("unsigned low word", next_unsigned(369 ## u128), "370")
check_wide("signed high word", next_signed(((1 ## i128) << 80) + 6), "1208925819614629174706183")
check_wide("signed negative", next_signed((0 ## i128) - ((1 ## i128) << 80)), "-1208925819614629174706175")
check_wide("unsigned high bit", next_unsigned(((1 ## u128) << 127) + 2), "170141183460469231731687303715884105731")
