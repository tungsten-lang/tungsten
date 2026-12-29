use ../lib/phase_rows
use ../lib/phase_quadratic
use ../lib/phase_orbit

-> test_rows()
  [3,5,7,11,13,17,19,23,29,31,37,43].each -> (p)
    a = PhaseRows.digits(p)
    b = PhaseOrbit.coefficients(p)
    if b.size != (p-1) / 2 then raise "length"
    (0..(b.size-1)).each -> (j)
      if a[j] != b[j]%p then raise "character"
    if p%4 == 3 && p > 3
      if a[(p+1) / 4] != PhaseQuadratic.digit(p) then raise "order two"
  rejected = 0
  [-1,2,9,"11",4099].each -> (p)
    begin
      PhaseRows.digits(p)
    rescue err
      rejected += 1
  if rejected != 5 then raise "validation"
  << "phase row checks passed"
test_rows()
