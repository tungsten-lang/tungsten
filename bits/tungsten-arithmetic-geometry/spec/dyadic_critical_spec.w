use ../lib/dyadic_critical

-> dyadic_tests()
  if DyadicCritical.counts(3) != [0,0,2] then raise "pair"
  if DyadicCritical.counts(7) != [0,4,2] then raise "quartic"
  if DyadicCritical.counts(17) != [4,4,8] then raise "half depth"
  if DyadicCritical.prime_witness(31) != [31,3] then raise "minus one"
  if DyadicCritical.prime_witness(97) != [97,3] then raise "plus one"
  if DyadicCritical.prime_witness(33) != [] then raise "composite"
  if DyadicCritical.depth(65537) != 14 then raise "deep"
  [3,5,19,23,63,391,997,1001,65537,2147483647].each -> (h)
    c = DyadicCritical.counts(h)
    if c[0]%2 != 0 || c[1]%4 != 0 || c[2]%2 != 0 || c[2] == 0 then raise "degrees"
  rejected = 0
  [1,4,2147483649,"7"].each -> (h)
    begin
      DyadicCritical.counts(h)
    rescue err
      rejected += 1
  if rejected != 4 then raise "accepted invalid length"
  << "dyadic critical OK"
dyadic_tests()
