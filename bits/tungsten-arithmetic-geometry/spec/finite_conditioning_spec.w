use ../lib/finite_conditioning

-> run()
  law = FiniteConditioning.new([1,1,1,1])
  x = [1,1,-1,-1]
  y = [1,-1,1,-1]
  coarse = [0,0,1,1]
  fine = [0,1,2,3]
  all = law.covariance_parts(coarse,x,y)
  raise "unconditional" if all[0] != 0
  selected = law.given([true,false,false,true])
  if selected.mass != 2 || selected.mean(x) != 0 || selected.mean(y) != 0
    raise "event normalization"
  parts = selected.covariance_parts(coarse,x,y)
  if parts[0] != 1 || parts[1] != 0 || parts[2] != 1
    raise "lost correlation"
  nonuniform = FiniteConditioning.new([1,2,3,4])
  z = [2,-1,Rational.new(1,3),-2]
  checks = 0
  mask = 1
  while mask < 16
    event = []
    i = 0
    while i < 4
      event.push((mask & (2 ** i)) != 0)
      i += 1
    trial = nonuniform.given(event)
    if !trial.tower?([0,0,0,0],coarse,z) || !trial.tower?(coarse,fine,z)
      raise "tower"
    c = trial.covariance_parts(coarse,z,y)
    raise "covariance" if c[0] != c[1]+c[2]
    checks += 1
    mask += 1
  rejected = 0
  begin
    selected.given([false,true,true,false])
  rescue error
    rejected += 1
  begin
    law.tower?(coarse,[0,1,0,1],x)
  rescue error
    rejected += 1
  begin
    FiniteConditioning.new([1,-1,1])
  rescue error
    rejected += 1
  raise "missing rejection" if rejected != 3
  << "Exact conditional moments passed [checks] nonempty events"
run()
