# Family 087, Appendix 08-segments, equations s4 and s5.
# All displayed finite decimals are rational. Rebuild the two polynomials
# from the factors, then convert using homogeneous Horner in the library.
use ../lib/bernstein

-> poly(a)
  BernsteinPolynomial.new(a)

-> fact(n)
  z = 1 ## int
  i = 2
  while i <= n
    z = (z ## int)*i
    i += 1
  z

-> even_poly(values)
  v = []
  values.each -> (x)
    v.push(0) if v.size > 0
    v.push(x)
  poly(v)

-> deficits()
  w2 = Rational.new(529,25)
  r2 = Rational.new(121,2500)
  g = r2*w2/(w2+1)
  chi = Rational.new(64,1000)
  inv = Rational.new(5,13)
  dk = Rational.new(125,44) ** 2
  dc = dk * 4 * (Rational.new(43,1000) ** 2)
  h = poly([0,1])
  u = h.square()
  s = even_poly([1,Rational.new(1,6),Rational.new(84,10000)])
  gu = s * even_poly([2,Rational.new(1,2),Rational.new(421,10000)]) * Rational.new(3,4)
  lc = poly([Rational.new(1456,3000),Rational.new(-406,1000)])
  half = poly([Rational.new(1456,3000),Rational.new(-203,1000)])
  ln = poly([Rational.new(16,100),Rational.new(-277,2000)])
  ds = poly([Rational.new(7052,100000),Rational.new(-754,10000)])
  bs = poly([Rational.new(281,1000),Rational.new(-254,1000)])
  ba = even_poly([Rational.new(4,3),Rational.new(1,20)]) * (Rational.new(193,1000) ** 2)
  bd = poly([Rational.new(8,100),0,0,Rational.new(78,1000)])

  # The i=1..7 terms of the first series contribute to degrees 0..12.
  # The i=0..7 terms of the second series contribute to degrees 0..14.
  coeff = []
  fcoeff = []
  i = 0
  while i <= 7
    ad = Rational.new(0)
    se = Rational.new(0)
    j = 0
    while j <= i
      power = (w2 * (-4)) ** j
      ad += power / fact(2*j+1) / fact(2*(i-j))
      se += power * 2 / fact(2*j+2) / fact(2*(i-j)+1)
      j += 1
    if i > 0
      coeff[i-1] = coeff[i-1] + g*2*(Rational.new(1,fact(2*i+1))-ad)
    coeff.push(g*2*se)
    if i >= 1 && i <= 6
      neg_power = (w2 * (-1)) ** i
      delta = Rational.new(1) - neg_power
      term = g * 2 * (4 ** i) * delta / fact(2*i+2)
      fcoeff.push(term)
    i += 1
  pu = even_poly(coeff) + Rational.new(1,4000)
  fs = even_poly(fcoeff)
  third = Rational.new(1,3)
  cost4 = u*Rational.new(584,10000) + Rational.new(1,4000) + u*ba*chi + bd.square()*inv
  end4 = pu + s*(gu*half*third + ba)
  t4 = u*fs*(chi+1) - s.square()*cost4 - u*pu*s*chi - u.square()*end4.square()*inv
  cost5 = (gu*ln + ds.square()*(dk*12) + bs.square()*(dc*12))*third
  cost5 = cost5 + bs.square()*inv + u*Rational.new(27,1000)
  end5 = pu + s*gu*lc*third
  t5 = fs*(chi+1) - s.square()*cost5 - u*end5.square()*inv - pu*s*chi
  [t4,t5]

-> run()
  lo = Rational.new(4,25)
  hi = Rational.new(27,50)
  ts = deficits()
  expected = [[173,576,770,412],[1586,701,408,407]]
  i = 0
  while i < 2
    beta = ts[i].on_interval(lo,hi)
    raise "degree" if beta.size != 33 - 2*i
    bounds = []
    j = 0
    while j < beta.size
      block = j / 8
      block = 3 if block > 3
      value = (beta[j]*100000).floor
      if block == bounds.size
        bounds.push(value)
      elsif value < bounds[block]
        bounds[block] = value
      j += 1
    j = 0
    while j < 4
      raise "grouped minimum" if bounds[j] != expected[i][j]
      j += 1
    << "T([i+4]) original floors [bounds]"
    i += 1
  # Prove a sharper common lower bound for each interval, and rule out
  # the next decimal by a point evaluation.
  targets = [1736898,4172100]
  points = [lo,Rational.new(472273,1000000)]
  i = 0
  while i < 2
    bound = Rational.new(targets[i],1000000000)
    proof = ts[i].lower_bound(lo,hi,bound,18)
    if proof[0] != "proved" || (ts[i].at(points[i])*1000000000).floor != targets[i]
      raise "unverified bracket"
    << "T([i+4]) minimum times 10^9 has floor [targets[i]] in [proof[1]] cells"
    i += 1
run()
