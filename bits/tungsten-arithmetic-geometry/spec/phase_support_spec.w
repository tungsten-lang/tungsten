use ../lib/phase_support

-> test_support()
  v = PhaseSupport.initial(5)
  if v.size != 4 then raise "prime divisors"
  a = PhaseSupport.keep(5,v,[1,-4])
  if a.size != 1 || a[0][0] != 4 || a[0][1] != 2 then raise "first element"
  b = PhaseSupport.keep(5,a,[1,1,-3])
  if b.size != 0 || a.size != 1 || v.size != 4 then raise "common candidates"
  # On the smaller selection (1,-3) the flip count is three.
  # The extra cycle of length eight must not mask those flips.
  if PhaseSupport.keep(12,[[4,2]],[1,-3,8]).size != 0 then raise "local power"
  if PhaseSupport.keep(5,[[4,2]],[2,-1,-1,1]).size != 1 then raise "positive top"
  if PhaseSupport.keep(8,[[8,2]],[-4,-4]).size != 1 then raise "multiple negative cycles"
  if PhaseSupport.keep(4,[[4,2]],[1,-1,1,1]).size != 0 then raise "positive cut"
  if PhaseSupport.initial(1).size != 0 then raise "singleton"
  rejected = 0
  [[0,5],[5,1],[1,-3],[6,-1]].each -> (row)
    begin
      PhaseSupport.keep(5,v,row)
    rescue err
      rejected += 1
  if rejected != 4 then raise "cycle validation"
  << "phase support checks passed"
test_support()
