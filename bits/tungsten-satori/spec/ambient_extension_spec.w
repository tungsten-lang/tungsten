use ../lib/satori

# Restrict sl2^3 to diagonal sl2. The input adjoint occurs twice
# more, in linear combinations crossing all three factors. Interleave
# coordinates so that contiguous slicing cannot find the decomposition.
adj = [[{},{2 => Q_ONE},{0 => [-2,1]}],
       [{2 => Q_NEG_ONE},{},{1 => [2,1]}],
       [{0 => [2,1]},{1 => [-2,1]},{}]]
heads = []
table = []
9.times -> (_) table.push(Array.new(9,nil))
adj.each_with_index -> (cols,i)
  h = {}
  3.times -> (c)
    h[3*i+c] = Q_ONE
    cols.each_with_index -> (col,j)
      col.each -> (k,q) table[3*i+c][3*j+c] = {3*k+c => q}
  heads.push(h)
split = AmbientSplit.new(table,heads,adj).discover()
if split == nil || split.copies.size != 2 || !split.central.empty?()
  raise "wrong adjoint multiplicity"
if split.projector(adj) != nil
  raise "separated equivalent actions"
profile = BracketResponse.new(split).discover()
if profile == nil || profile.inputs != 6
  raise "missing two-copy experiment"
profile.response.each_with_index -> (row,i)
  result = {}
  row.each -> (j,q) poly_add_scaled!(result,profile.inverse[j],q)
  if result != {i => Q_ONE}
    raise "incorrect response inverse"

# A hidden central ideal is recovered but inaccessible to the experiment.
larger = table.map(-> (row) row+[nil])
larger.push(Array.new(10,nil))
hidden = AmbientSplit.new(larger,heads,adj).discover()
if hidden == nil || hidden.central != [{9 => Q_ONE}] || BracketResponse.new(hidden).discover() != nil
  raise "certified a response missing a central direction"
if AmbientSplit.new(table,heads,[adj[1],adj[0],adj[2]]).discover() != nil
  raise "accepted inconsistent action"
plane = PlaneOrbit.new(adj).discover()
if plane == nil || plane.span.samples.size != 6 || plane.dual.samples.size != 6
  raise "missed the simple quadratic extension"
if SimpleOrbit.new(plane.table).discover() != nil || PlaneOrbit.new([[{}]]).discover() != nil
  raise "incorrect seed rank"

# The four weight spaces of a binary cubic. The skew pairing on one
# copy leaves three alternating forms on two copies. Jacobi determines
# their six pairings and forces a nonsingular residual Gram matrix.
rho = [[{}, {0 => [1,3]}, {1 => [2,3]}, {2 => Q_ONE}],
       [{1 => [3,1]}, {2 => [2,1]}, {3 => Q_ONE}, {}],
       [{0 => Q_NEG_ONE}, {1 => [-1,3]}, {2 => [1,3]}, {3 => Q_ONE}]]
gap = MetricGap.new("discGrade","discStab",TY_RAT_SINGLETON,[],rho).discover()
if gap == nil || gap.forms.size != 3 || gap.jacobi.samples.size != 6
  raise "missing Jacobi constraints"
if gap.target.rows != [{2 => [-3,10]},{1 => [3,20]},{0 => [-3,10]}]
  raise "incorrect residual Gram matrix"
if gap.string_scales() != [Q_ONE,Q_ONE,Q_ONE,Q_ONE]
  raise "failed to identify the original cubic string"
scaled = [[{}, {0 => [2,3]}, {1 => [8,3]}, {2 => Q_ONE}],
          [{1 => [3,2]}, {2 => [1,2]}, {3 => Q_ONE}, {}],rho[2]]
other = MetricGap.new("scaled","scaledStab",TY_RAT_SINGLETON,[],scaled).discover()
if other == nil || other.string_scales() != [[1,8],[1,4],Q_ONE,Q_ONE]
  raise "did not transport the lowering coefficients"
rho[1][0] = {}
if MetricGap.new("bad","badStab",TY_RAT_SINGLETON,[],rho).discover() != nil
  raise "accepted a broken pairing"
<< "Checked ambient splittings, simple quadratic extensions and the cubic metric obstruction"
