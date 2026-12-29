use ../lib/phase_orbit

-> cases()
  if PhaseOrbit.coefficients(3) != [7] then raise "base"
  if PhaseOrbit.coefficients(5) != [1,3] then raise "five"
  if PhaseOrbit.coefficients(7) != [1,44,13] then raise "seven"
  if PhaseOrbit.coefficients(11) != [23,40,99,98,32] then raise "second digit"
  if PhaseOrbit.coefficients(13) != [53,82,30,144,162,66] then raise "thirteen"
  failures = 0
  [2,9,211].each -> (p)
    begin
      PhaseOrbit.coefficients(p)
    rescue err
      failures += 1
  if failures != 3 then raise "bad parameter"
  << "outer orbit checks passed"
cases()
