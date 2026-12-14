use ../lib/bernstein

-> run()
  f = BernsteinPolynomial.new([1,-4,4])
  if f.lower_bound(0,1,0)[0] != "unknown" || f.lower_bound(0,1,0,1)[0] != "proved"
    raise "subdivision"
  trial = f.lower_bound(0,1,Rational.new(1,100),1)
  if trial[0] != "below" || trial[2] != Rational.new(1,2) || f.at(trial[2]) != 0
    raise "missing midpoint"
  g = BernsteinPolynomial.new([3,1])
  p = g.square() - f * 2
  beta = p.on_interval(-1,2)
  if beta.size != 3 || beta[0] != p.at(-1) || beta[2] != p.at(2)
    raise "endpoint coefficients"
  if beta[0] + beta[1]*2 + beta[2] != p.at(Rational.new(1,2))*4
    raise "midpoint"
  rejected = 0
  begin
    g.on_interval(1,1)
  rescue error
    rejected += 1
  begin
    g.at(~0.25)
  rescue error
    rejected += 1
  raise "bad input" if rejected != 2
  << "Exact Bernstein conversion, subdivision and lower-bound witnesses passed"
run()
