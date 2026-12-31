use ../lib/prime_multiplicity
-> check()
  f = [6,3,4,1,0]
  g = PrimeMultiplicity.triple(f,7)
  if g.size != 2 || g[0] != 6 || g[1] != 1 then raise "triple at one"
  if f.size != 5 || f[0] != 6 then raise "mutation"
  if PrimeMultiplicity.triple([1,5,1],7).size != 1 then raise "double"
  if PrimeMultiplicity.triple([1],3).size != 1 then raise "constant"
  if PrimeMultiplicity.triple([1,0,0,1],3).size != 4 then raise "inseparable"
  if PrimeMultiplicity.triple([1,0,3,0,3,0,1],7).size != 3 then raise "nonrational"
  if PrimeMultiplicity.triple([0,0,0,0,1],100000007).size != 3 then raise "fourth"
  (0..2).each -> (i)
    rejected = false
    begin
      if i == 0 then PrimeMultiplicity.triple([1],15)
      if i == 1 then PrimeMultiplicity.triple([0],7)
      if i == 2 then PrimeMultiplicity.triple([9],7)
    rescue err
      rejected = true
    if !rejected then raise "missing rejection"
  << "prime multiplicity tests passed"
check()
