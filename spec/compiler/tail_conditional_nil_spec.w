# An integer parameter does not imply an integer result on fallthrough.
-> maybe_value(x) (i64)
  return x if x > 0

-> check_value(x) (i64)
  raise "negative" if x < 0

raise "taken arm" if maybe_value(42) != 42
raise "missing else" if maybe_value(0) != nil
raise "conditional raise" if check_value(0) != nil
<< "PASS implicit nil in typed functions"
