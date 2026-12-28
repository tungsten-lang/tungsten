use ../lib/phase_neighbor

-> neighbor_tests()
  if !PhaseNeighbor.certifies(5) then raise "boundary"
  if PhaseNeighbor.digits(7) != [2,5,4] then raise "small"
  if PhaseNeighbor.digits(37) != [31,18,0] then raise "vanishing quadratic"
  if PhaseNeighbor.digits(16843) != [0,1690,13840] then raise "vanishing constant"
  if !PhaseNeighbor.certifies(16843) then raise "rescue"
  [7,11,13,17,101,257].each -> (p)
    if PhaseNeighbor.digits(p)[0] != PhaseParity.constant(p) then raise "old digit"
  if PhaseNeighbor.plus_order(3) != 2 then raise "small flip"
  if PhaseNeighbor.plus_order(7) != 3 then raise "two cycles"
  if PhaseNeighbor.plus_order(17) != 8 then raise "flip"
  if PhaseNeighbor.plus_order(31) != 0 then raise "inconclusive"
  errors = 0
  [1,5,9,3000001,"7"].each -> (p)
    begin
      PhaseNeighbor.digits(p)
    rescue err
      errors += 1
  if errors != 5 then raise "expected rejections"
  << "phase neighbor OK"
neighbor_tests()
