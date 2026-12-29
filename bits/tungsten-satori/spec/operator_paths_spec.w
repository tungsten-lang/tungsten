use ../lib/satori

# gl(d) modulo its scalar center. Compute the expected action directly
# by removing the trace. Neither a root decomposition nor any diagonal
# operators are passed to OperatorPaths.
-> unit_bracket(d,u,v)
  row = {}
  u.each -> (i,a)
    v.each -> (j,b)
      if i%d == j / d
        poly_add_scaled!(row,{i / d*d+j%d => q_mul(a,b)},Q_ONE)
      if j%d == i / d
        poly_add_scaled!(row,{j / d*d+i%d => q_mul(a,b)},Q_NEG_ONE)
  row

-> quotient_matrix(d,u)
  out = []
  trace = Q_ZERO
  d.times -> (j)
    out.push({})
    if u[j*d+j] != nil
      trace = q_add(trace,u[j*d+j])
  u.each -> (i,c) out[i%d][i / d] = c
  d.times -> (j)
    poly_add_scaled!(out[j],{j => Q_ONE},q_neg(q_div(trace,[d,1])))
  out

-> reject_path(reason,trial)
  failure = ""
  begin
    trial.call()
  rescue err
    failure = err.to_s
  if failure != reason
    raise "wrong operator failure: "+failure

-> check_quotient(d,shear)
  n = d*d
  center = {}
  d.times -> (i) center[i*d+i] = Q_ONE
  basis = []
  n.times -> (i)
    col = {i => Q_ONE}
    if shear && i%3 != 0
      col[i-1] = i%2 == 1 ? [1,2] : [-2,3]
    basis.push(col)
  frame = RationalBasis.new(basis).solve()
  table = []
  basis.each -> (u)
    row = []
    basis.each -> (v)
      h = frame.coordinates(unit_bracket(d,u,v))
      row.push(h.empty?() ? nil : h)
    table.push(row)
  ideal = frame.coordinates(center)
  letters = []
  ops = []
  (d-1).times -> (j)
    [j*d+j+1,(j+1)*d+j].each -> (i)
      seed = {i => Q_ONE}
      ops.push(quotient_matrix(d,seed))
      # Representatives may have arbitrary scalar parts.
      poly_add_scaled!(seed,center,q_div([i+1,1],[3,1]))
      letters.push(frame.coordinates(seed))
  target = basis.map(-> (u) quotient_matrix(d,u))
  plan = OperatorPaths.new(table,letters,[ideal])
  if plan.rank != n-1 || plan.depth != (d == 2 ? 2 : d-1) || plan.evaluate(ops) != target
    raise "wrong quotient transport"
  # The second traversal uses the opposite order, another lift of
  # each generator and a redundant linear combination.
  changed = letters.reverse.map -> (v) poly_add_scaled!(v.dup(),ideal,Q_NEG_ONE)
  images = ops.reverse
  changed.push(poly_add_scaled!(changed[0].dup(),changed[1],[3,2]))
  combo = []
  d.times -> (k) combo.push(poly_add_scaled!(images[0][k].dup(),images[1][k],[3,2]))
  images.push(combo)
  other = OperatorPaths.new(table,changed,[ideal,poly_scale(ideal,[2,1])])
  if other.evaluate(images) != target
    raise "basis or path dependence"
  altered = images.dup()
  altered.pop()
  altered.push(images[0])
  reject_path("roots: inconsistent operator paths", -> () other.evaluate(altered))
  bad = ops.dup()
  bad[0] = bad[0].map(-> (col) poly_scale(col,[2,1]))
  reject_path("roots: inconsistent operator paths", -> () plan.evaluate(bad))
  reject_path("roots: simple generators do not span the quotient", -> () OperatorPaths.new(table,[letters[0]],[ideal]))
  reject_path("roots: kernel is not an ideal", -> () OperatorPaths.new(table,letters,[ideal,letters[0]]))
  if plan.evaluate(ops) != target
    raise "failed path polluted shared plan"

check_quotient(2,false)
check_quotient(3,true)
check_quotient(4,true)
<< "Quotient frames, commutator paths and dependent generator checks passed"
