# A `begin` with no rescue or ensure clause groups statements: it has the value
# of its last one, its assignments reach the code after it, and an error raised
# in it goes to the enclosing handler. Compiled, one that assigned a variable
# next to a closure that captures another used to stop the compiler.
#
# Cross-engine parity spec (scripts/parity.sh).

double = ->(x) x * 2
twice = ->(x) double.call(double.call(x))

sum = begin
  a = 3
  a + twice.call(a)
<< "value [sum], assigned [a]"

begin
  b = twice.call(1)
<< "statement [b]"

-> fail_inside(f)
  begin
    f.call(1)
    raise "inner"

caught = begin
  fail_inside(twice)
rescue e
  e.to_s
<< "propagates [caught]"

<< (3 ∈ [1, 2, twice.call(1) - 1])
<< (3 ∉ [1, 2])
