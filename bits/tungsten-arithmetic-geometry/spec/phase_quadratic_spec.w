use ../lib/phase_quadratic

-> test_digit()
  [[7,6],[11,10],[19,3],[31,5],[43,36],[107,103],[139,45]].each -> (t)
    if PhaseQuadratic.digit(t[0]) != t[1] then raise "quadratic digit"
  rejected = 0
  [0,3,5,15,200003,"7"].each -> (p)
    begin
      PhaseQuadratic.digit(p)
    rescue err
      rejected += 1
  if rejected != 6 then raise "prime validation"
  << "phase quadratic checks passed"
test_digit()
