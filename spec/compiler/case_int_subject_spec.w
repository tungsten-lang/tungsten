# A `case` over three or more integers compiles to a switch. Its subject can be
# anything: nil used to raise "expected int, got Nil" (before that, it matched
# `when 0`), and so did a string. A Float equals a literal, not a constant.

-> check(name, got, want)
  if got == want
    << "PASS " + name
  else
    << "FAIL " + name + ": got " + got.to_s + ", want " + want.to_s

ZERO = 0
ONE = 1
TWO = 2

-> literal(v)
  case v
  when 0
    return "zero"
  when 1
    return "one"
  when 2
    return "two"
  "miss"

-> constant(v)
  case v
  when ZERO
    return "zero"
  when ONE
    return "one"
  when TWO
    return "two"
  "miss"

-> value(v)
  case v
  when 0 then "zero"
  when 1 then "one"
  when -2 then "minus two"
  else "miss"

-> code(n)
  if n > 2
    return nil
  n

check("ints", [literal(0), constant(1), value(-2), literal(3)].join(" "), "zero one minus two miss")
[nil, true, false, "", "1", :one, [], 1 << 64, -(1 << 64), 1/2].each -> (v)
  check("literals, " + type(v), literal(v), "miss")
  check("constants, " + type(v), constant(v), "miss")
  check("value, " + type(v), value(v), "miss")
check("a nil result", constant(code(3)), "miss")
check("exact numbers", [literal(2.0), constant(2.0), literal(4/2)].join(" "), "two two two")
check("a Float and literals", [literal(~2.0), literal(~2.5), literal(~0.0 / ~0.0)].join(" "), "two miss miss")
check("a Float and constants", constant(~2.0), "miss")
