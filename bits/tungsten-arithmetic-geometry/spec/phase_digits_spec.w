use ../lib/phase_digits

-> digit_checks()
  if !PhaseDigits.unramified(10,5) then raise "leaf"
  if !PhaseDigits.unramified(210,7) then raise "recursive"
  if PhaseDigits.unramified(29*(4*29+2),29) then raise "singular leaf"
  if PhaseDigits.unramified(5*25,5) then raise "ramified depth"
  if PhaseDigits.unramified(17,7) then raise "not a divisor"
  if PhaseDigits.unramified(7*(6*7+1),7) then raise "second child divisible"
  if PhaseDigits.unramified(7*(7*7+1),7) then raise "first child divisible"
  (7..97).each -> (p)
    if PhaseParity.prime(p)
      if PhaseDigits.unramified(p*(4*p+2),p) != (p != 29) then raise "explicit family [p]"
      short = PhaseDigits.unramified(p*(4*p*p+4*p+2),p)
      long = PhaseDigits.unramified(p*(4*p*p*p+4*p*p+4*p+2),p)
      if short != long then raise "repeated digit [p]"
  errors = 0
  [[2,3],[50,2],[90,9],[3011,3011]].each -> (t)
    begin
      PhaseDigits.unramified(t[0],t[1])
    rescue err
      errors += 1
  if errors != 4 then raise "validation"
  << "phase digit checks passed"
digit_checks()
