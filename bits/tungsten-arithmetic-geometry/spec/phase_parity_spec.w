use ../lib/phase_parity

-> phase_tests()
  if PhaseParity.negating_power(7) != 0 || PhaseParity.negating_power(13) != 6 then raise "order"
  if PhaseParity.constant(5) != 3 then raise "V'(0)"
  if PhaseParity.coefficient(7) != [3,5] then raise "series"
  if PhaseParity.certificate(4) != ["flip",3,1] then raise "first even"
  if PhaseParity.certificate(5) != ["parity",5,1] then raise "first odd"
  if PhaseParity.certificate(8) != [] || PhaseParity.certificate(9) != [] then raise "unknown"
  if PhaseParity.certificate(10) != ["constant",11,PhaseParity.constant(11)] then raise "Eisenstein"
  if PhaseParity.certificate(17) != ["power",17,1] then raise "dyadic"
  if PhaseParity.certificate(101) != ["parity",101,25] then raise "first large prime"
  if PhaseParity.certificate(102) != ["flip",101,50] then raise "nonprime dimension"
  rejected = 0
  [1,2,3,32767].each -> (h)
    begin
      PhaseParity.certificate(h)
    rescue err
      rejected += 1
  begin
    PhaseParity.coefficient(15)
  rescue err
    rejected += 1
  if rejected != 5 then raise "invalid input"
  << "phase parity OK"
phase_tests()
