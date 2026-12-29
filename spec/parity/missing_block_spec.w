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
twice(4) -> (x)
  << x
