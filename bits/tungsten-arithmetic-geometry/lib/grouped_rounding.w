# Nearest projected point with a different whole-number period in
# each coordinate. See GROUPED_ROUNDING.md for the quotient and ties.
use tungsten-arithmetic-geometry/correlated_rounding

+ GroupedRounding
  -> .count(periods)
    if periods.class_name != "Array" || periods.size < 2 then raise "expected two or more periods"
    g = periods[0]
    v = Rational.new(periods.size)
    periods.each -> (m)
      if !m.is_a?(Integer) || m <= 0 then raise "expected positive integral periods"
      g = g.gcd(m)
      v *= m
    (v / g).numerator

  # xs must sum to zero. Two centers have the same key exactly when
  # each coordinate difference is a multiple of its assigned period.
  -> .project(xs,periods)
    GroupedRounding.count(periods)
    s = periods.size
    if xs.class_name != "Array" || xs.size != s then raise "wrong number of coordinates"
    answer = CorrelatedRounding.project(xs,1)
    phase = answer[0][0]
    shift = Rational.new(phase,s)
    key = [phase]
    i = 0
    while i < s
      lift = answer[1][i]+shift
      if lift.denominator != 1 then raise "nonintegral lift"
      key.push(CorrelatedRounding.residue(lift.numerator,periods[i]))
      i += 1
    [key,answer[1],answer[2]]

  # The rows represent a partition into r groups of positive integer
  # shares. Input values are the totals per group, in units where the
  # forbidden transversal sum has magnitude one.
  -> .separator(totals,weights)
    GroupedRounding.count(weights)
    r = weights.size
    if totals.class_name != "Array" || totals.size != r then raise "wrong number of groups"
    periods = []
    xs = []
    (0..(r-1)).each -> (j)
      periods.push((Rational.new(weights[j])*(r-1)).numerator)
      xs.push(ScaleRounding.exact(totals[j])*(r-1) / 2)
    answer = GroupedRounding.project(xs,periods)
    [answer[0],GroupedRounding.count(periods)]

  # Number of colors forced when *every* sum-zero input is allowed
  # and every monochromatic transversal must miss an exact unit sum.
  # Returns [integer lower bound, integer upper bound, slice density].
  -> .universal(s)
    if !s.is_a?(Integer) || s < 2 then raise "expected an integer dimension >= 2"
    total = Rational.new(0)
    choose = Rational.new(1)
    den = Rational.new(1)
    j = 0
    while 2*j < s
      v = choose*Rational.new(s-2*j)**(s-1)
      total += j%2 == 0 ? v : 0-v
      j += 1
      choose = choose*(s+1-j) / j
    j = 1
    while j < s
      den *= 2*j
      j += 1
    density = total / den
    lower = (Rational.new(s)**(s-1) / density).ceil
    upper = (s*Rational.new(s-1)**(s-1)).numerator
    [lower,upper,density]
