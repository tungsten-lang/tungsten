# A method that calls its block, called without one, raises an error that can be
# rescued. Compiled programs crashed.
-> twice(x)
  yield x
  yield x + 1

begin
  twice(3)
  << "not reached"
rescue e
  << "no block"
begin
  [1, 2].each
  << "not reached"
rescue e
  << "no block"
-> apply(&block)
  block(1) + block(2)

# So does a method that was given something else in its place.
["b", 5, [1, 2], nil].each -> (value)
  begin
    << apply(value)
    << "not reached"
  rescue e
    << "[e]"
<< apply() -> (x)
  x * 3
twice(4) -> (x)
  << x
