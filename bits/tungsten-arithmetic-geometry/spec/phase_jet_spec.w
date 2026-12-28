use ../lib/phase_jet

-> jet_examples()
  if PhaseJet.interval_size(23) != 2 || PhaseJet.interval_size(101) != 9 then raise "interval"
  if PhaseJet.degrees(23,[23,0]) != [] then raise "boundary"
  p = 101
  # Synthetic inputs. One admissible factor degree with A=B=U=1.
  v = [p**3,-p**3,0,2*p*p,0,0,p,0,0,0,0,0]
  if PhaseJet.degrees(p,v) != [6] then raise "admissible"
  v[0] = 2*p**3
  if PhaseJet.degrees(p,v) != [] then raise "constant mismatch"
  v[0] = p**3
  v[1] = -2*p**3
  if PhaseJet.degrees(p,v) != [] then raise "nonsquare"
  v[1] = 0
  v[2] = -p**3
  if PhaseJet.degrees(p,v) != [] then raise "even degree"
  v[2] = p*p
  if PhaseJet.degrees(p,v) != [] then raise "third digit"
  if !PhaseJet.admissible(7,[0,1,6],[0,2,0],[0,1,0]) then raise "common factor"
  if PhaseJet.admissible(7,[0,1,4],[0,2,0],[0,1,0]) then raise "hidden nonsquare"
  if PhaseJet.admissible(7,[1,0],[0,0],[0,1]) then raise "order"
  if !PhaseJet.admissible(7,[0],[0],[0]) then raise "zero"
  errors = 0
  [[23,[]],[23,[0,0]],[23,[1,0]],[25,[25,0]],[19,[0,0]]].each -> (pair)
    begin
      PhaseJet.degrees(pair[0],pair[1])
    rescue err
      errors += 1
  begin
    PhaseJet.admissible(7,[0],[7],[0])
  rescue err
    errors += 1
  if errors != 6 then raise "expected rejections"
  << "phase jet OK"
jet_examples()
