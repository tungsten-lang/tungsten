use ../lib/phase_norm

-> test_norm()
  # A1=1, A2=10/9. For 5, odd valuation of q cancels
  # the valuation of A2 when the top power has two multiples.
  if PhaseNorm.residues(5)[2] != 2 then raise "A2 at 5"
  if PhaseNorm.residues(7)[2] != -1 then raise "A2 at 7"
  if !PhaseNorm.reject(3,3) || PhaseNorm.reject(9,3) then raise "valuation"
  if !PhaseNorm.reject(5,3) || PhaseNorm.reject(7,3) then raise "character"
  if !PhaseNorm.reject(9,5) || PhaseNorm.reject(10,5) then raise "valuation one"
  if PhaseNorm.reject(2,5) == false then raise "top power one"
  rejected = 0
  [[0,7],[3,9],[3,4099],[1000000000001,5],[3,"5"]].each -> (t)
    begin
      PhaseNorm.reject(t[0],t[1])
    rescue err
      rejected += 1
  if rejected != 5 then raise "validation"
  << "phase norm checks passed"
test_norm()
