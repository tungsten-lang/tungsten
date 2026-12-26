# `+` on values that do not add says which types they are, the same on every
# engine. Compiled, `nil + 1` said "cannot add incompatible types", and a String
# plus a number was cut off ("undefined method '+").
#
# Cross-engine parity spec (scripts/parity.sh).

-> add(a, b)
  begin
    a + b
  rescue e: TypeError
    e.message

<< add("age: ", 41)
<< add(41, " years")
<< add("a", nil)
<< add(nil, 1)
<< add(1, nil)
<< add(nil, nil)
<< add(true, 1)
<< add([1], nil)

total = nil
begin
  total += 1
rescue e: TypeError
  << e.message

# These do add.
<< add("a", "b")
<< add(1, 2)
