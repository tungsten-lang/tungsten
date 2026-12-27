use ../lib/correlated_rounding

# Independent full-period calculation using fractions, including
# non-coprime periods, translated residues and negative weights.
-> slow_moments(terms, n)
  sum = Rational.new(0)
  squares = Rational.new(0)
  j = 0
  while j < n
    y = Rational.new(0)
    terms.each -> (term)
      x = Rational.new(j+term[1],term[0])
      y += (x-x.floor)*term[2]
    sum += y
    squares += y*y
    j += 1
  avg = sum / n
  [n,avg,squares / n - avg*avg]

-> check_projection(xs)
  s = xs.size
  cap = Rational.new(s-1,2*s)
  answer = CorrelatedRounding.project(xs,s-1)
  key = answer[0]
  y = answer[1]
  r = answer[2]
  if key.size != s || key[0] < 0 || key[0] >= s then raise "phase"
  total = Rational.new(0)
  loss = Rational.new(0)
  i = 0
  while i < s
    if y[i]+r[i] != xs[i] || r[i].abs > cap then raise "cell"
    if i == 0 && r[i] == 0-cap then raise "negative tie"
    if i > 0 && r[i] == cap then raise "positive tie"
    if i+1 < s && (key[i+1] < 0 || key[i+1] >= s-1) then raise "key"
    total += y[i]
    loss += r[i]*r[i]
    i += 1
  if total != 0 then raise "conservation"
  # Test every adjacent integer lift, independently of the sort.
  mask = 0
  while mask < 2**s
    sum = Rational.new(0)
    norm = Rational.new(0)
    lead = nil
    j = 0
    while j < s
      e = xs[j] - xs[j].floor - ((mask >> j) & 1)
      if j == 0 then lead = e
      sum += e
      norm += e*e
      j += 1
    other = norm - sum*sum / s
    if other < loss || (other == loss && lead - sum / s > r[0]) then raise "minimization"
    mask += 1
  key

-> check_all()
  if CorrelatedRounding.moments([]) != [1,0,0] then raise "empty"
  (1..9).each -> (d)
    (1..8).each -> (e)
      (0..3).each -> (a)
        terms = [[d,a-5,2],[e,1,Rational.new(-3,5)],[d,2,1]]
        n = d*e / d.gcd(e)
        if CorrelatedRounding.moments(terms) != slow_moments(terms,n) then raise "period moments"
  if CorrelatedRounding.moments([[2,0,1],[2,1,1]]) != [2,Rational.new(1,2),0] then raise "cancel"
  if CorrelatedRounding.cyclic_bounds(31,6,1) != [Rational.new(80,961),Rational.new(400,961)]
    raise "perfect difference set"
  if CorrelatedRounding.cyclic_bounds(4,3,2) != [Rational.new(5,64),Rational.new(5,64)]
    raise "even period"
  if CorrelatedRounding.cyclic_bounds(6,2) != [Rational.new(2,27),Rational.new(2,27)]
    raise "common divisor"
  if CorrelatedRounding.cyclic_bounds(1,0) != [0,0] then raise "empty set"
  if CorrelatedRounding.cyclic_extrema([16,8,4,2,1],2) != [[3,0],5,20] then raise "cyclic optima"
  if CorrelatedRounding.cyclic_extrema([1,1,-2],3) != [[1,2,0],0,0] then raise "full profile"
  if CorrelatedRounding.cyclic_extrema([2,1],0) != [[],0,0] then raise "zero shifts"
  huge = 2**48
  wide = CorrelatedRounding.moments([[huge,0,1],[huge+1,0,1]])
  if wide[0] != (2**96)+huge then raise "wide lcm"
  if CorrelatedRounding.covariance(huge,0,huge+1,0) != 0 then raise "coprime"
  (2..7).each -> (s)
    tied = []
    (0..s-1).each -> (i)
      tied.push(Rational.new(2*i-s+1,2*s))
    check_projection(tied)
  (-3..3).each -> (i)
    (-3..3).each -> (j)
      x = Rational.new(i,5)
      y = Rational.new(j,5)
      a = check_projection([x,y,0-x-y])
      b = check_projection([x+2,y-2,0-x-y])
      if a != b then raise "translation"
  if CorrelatedRounding.polynomial_range([2,-3,1],[3,-2,2],Rational.new(1,2)) != [Rational.new(1,2),3]
    raise "Horner enclosure"
  if CorrelatedRounding.polynomial_range([2,-3,1],[3,-2,2],Rational.new(1,2),1) != [-3,-1]
    raise "quotient"
  if CorrelatedRounding.polynomial_range([1],[1],2,1) != [0,0] then raise "constant"
  rejected = 0
  begin
    CorrelatedRounding.moments([[0,1,2]])
  rescue error
    rejected += 1
  begin
    CorrelatedRounding.moments([[7,1,~2.0]])
  rescue error
    rejected += 1
  begin
    CorrelatedRounding.project([1,1],2)
  rescue error
    rejected += 1
  begin
    CorrelatedRounding.project([0,0],0)
  rescue error
    rejected += 1
  begin
    CorrelatedRounding.polynomial_range([2],[1],1)
  rescue error
    rejected += 1
  begin
    CorrelatedRounding.cyclic_bounds(12,3,1)
  rescue error
    rejected += 1
  begin
    CorrelatedRounding.cyclic_extrema([1,2],1)
  rescue error
    rejected += 1
  if rejected != 7 then raise "input validation"
  << "correlated rounding OK"
check_all()
