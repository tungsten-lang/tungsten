# Values that differed between the engines, or were errors, one by one.
<< nil.inspect
<< true.inspect
<< [nil, false].map(-> (v) v.inspect).to_s
r = 3.times -> (i) i
<< r
r = 0.times -> (i) i
<< r

# A step is evaluated once, and moves the counter on.
calls = []
step = -> (n)
  calls.push(n)
  n
<< ((1..9) / step.call(2)).to_s
<< calls
[0, -1].each -> (n)
  begin
    (1..9) / n
  rescue e
    << e
begin
  (1..9) / 0
rescue e
  << e

# 0 has no unit: quantities and money add up from the first of them.
q = [5 kg, 2 kg]
<< q.sum
<< q.sum(1 kg)
<< q.map(-> (x) x * 2).sum
<< [$5, $2].sum
<< [5m, 2m].sum
<< [].sum
begin
  q.sum(0)
rescue e
  << e

# An operator between an array and a value goes to each element.
+ P
  -> new(@n)
  -> +(o)
    @n + o
<< [P.new(1), P.new(2)] + 2
begin
  [P.new(1)] - 1
rescue e
  << e

# An error of the runtime has its class.
begin
  "a" * -1
rescue e: ArgumentError
  << "[type(e)] [e.message]"
