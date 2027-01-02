# A quantity supports explicit substitution before a local x exists.
unbound = 3x
if 3x.evaluate(x: 7) != 21 || unbound.evaluate({"x" => 0}) != 0 || unbound.unit_name != "x"
  raise "lost the unbound coefficient"
missing = false
begin
  unbound.evaluate(y: 7)
rescue err
  missing = true
if !missing
  raise "silently dropped the unbound factor"

# Binding a symbolic x keeps both compact and explicit products evaluable.
x = Expression.variable(:x)
y = Expression.variable(:y)
scaled = 3x
if scaled != 3 * x || scaled.evaluate({x: 7}) != 21 || 3x.evaluate(x: 7) != 21
  raise "coefficient lost the symbolic factor"
point = {x: 2, y: 3}
if (3xy²).evaluate(x: 2, y: 3) != 54
  raise "named arguments must form one hash"
if (3xy²).evaluate(point) != 54 || ((xy)²).evaluate(point) != 36 || (xy²).evaluate(point) != 18
  raise "wrong power in symbolic product"

# A right-hand object must opt in. Do not reverse an arbitrary product.
+ Noncommuting
  -> *(other)
    99

rejected = false
begin
  value = 3 * Noncommuting.new()
rescue err
  rejected = true
if !rejected
  raise "reversed a noncommutative product"
<< "symbolic_coefficient_spec: passed"
