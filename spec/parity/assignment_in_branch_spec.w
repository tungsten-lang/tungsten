# A lambda or a range assigned inside a branch, a loop or a block is still there
# afterwards. Compiled code used to leave the variable nil: it looked for uses
# only in the branch itself, found none, and skipped building the value.

-> lambda_in_branch(n)
  if n == 1
    f = -> (x) x + 1
  f == nil ? "nil" : f.call(1).to_s

-> lambda_over_local(n)
  f = nil
  if n == 1
    f = -> (x) x + 10
  f == nil ? "nil" : f.call(1).to_s

-> lambda_over_parameter(f = nil)
  if f == nil
    f = -> (x) x + 100
  f.call(1)

-> lambda_in_loop(n)
  last = nil
  i = 0
  while i < n
    last = -> (x) x * 2
    i += 1
  last.call(21)

-> lambda_in_each(n)
  f = nil
  [n].each -> (i)
    f = -> (x) x * i
  f.call(5)

-> lambda_in_closure(n)
  f = nil
  go = -> (k)
    f = -> (x) x * k
  go.call(n)
  f.call(5)

-> range_in_branch(n)
  if n == 1
    r = (1..3)
    r.each -> (i)
      << "in range [i]"
  r == nil ? "nil" : r.sum.to_s

+ Setter
  -> new
    @f = nil
  -> init(f = nil, &)
    if f == nil
      f = -> (x) &(x)
    @f = f
    self
  -> run(x)
    @f == nil ? "nil" : @f.call(x).to_s

<< lambda_in_branch(1)
<< lambda_over_local(1)
<< lambda_over_local(2)
<< lambda_over_parameter()
<< lambda_over_parameter(-> (x) x + 5)
<< lambda_in_loop(2)
<< lambda_in_each(3)
<< lambda_in_closure(4)
<< range_in_branch(1)

setter = Setter.new
setter.init -> (x) x + 7
<< setter.run(1)
<< Setter.new.init(-> (x) x + 8).run(1)
