use ../lib/satori

# Dimensions here are cross-checks. Construction sees only a Cartan
# matrix and the node whose Dynkin label is one.
-> check_fundamental(cartan,node,expected)
  m = FundamentalModule.new(cartan,node).build()
  if m.weights.size != expected
    raise "wrong dimension " + m.weights.size.to_s + " at node " + node.to_s
  # The shortcut is exact precisely when all simple strings are short.
  short = m.weights.all?(-> (row) row.all?(-> (v) v.abs <= 1))
  if m.minuscule != short
    raise "wrong minuscule decision"
  m.up.each_with_index -> (e,i)
    if !e[0].empty?() || m.weights[0][i] != (i == node ? 1 : 0)
      raise "wrong highest weight"
    m.down.each_with_index -> (f,j)
      m.weights.each_with_index -> (w,k)
        h = m.commutator(e,f,k)
        if i == j && w[i] != 0
          poly_add_scaled!(h,{k => [w[i],1]},Q_NEG_ONE)
        if !h.empty?()
          raise "bad Chevalley commutator"
  m.parents.each_with_index -> (parent,k)
    if k > 0 && (parent[0] >= k || m.down[parent[1]][parent[0]] != {k => Q_ONE})
      raise "broken lowering path"
  m

-> check_nodes(cartan,dims)
  modules = []
  dims.each_with_index -> (d,i) modules.push(check_fundamental(cartan,i,d))
  modules.each -> (m)
    hits = 0
    modules.each -> (other)
      start = m.lowest(other)
      if start == nil
        next
      hits += 1
      rows = m.pairing(other,start)
      if RationalBasis.new(rows).solve() == nil
        raise "degenerate dual pairing"
      # Pairing construction uses only F along one lowering tree.
      # Check the other direction on every E and every pair of vectors.
      m.up.each_with_index -> (e,i)
        e.each_with_index -> (col,j)
          test = {}
          col.each -> (k,q) poly_add_scaled!(test,rows[k],q)
          other.up[i].each_with_index -> (right,t)
            right.each -> (k,q)
              if rows[j][k] != nil
                poly_add_scaled!(test,{t => rows[j][k]},q)
          if !test.empty?()
            raise "failed adjoint identity"
    if hits != 1
      raise "missing or ambiguous dual"

check_nodes([[2]],[2])
check_nodes([[2,-1],[-3,2]],[14,7])
check_nodes([[2,-1,0],[-1,2,-1],[0,-2,2]],[7,21,8])
check_nodes([[2,-1,0,0],[-1,2,-1,0],[0,-1,2,-1],[0,0,-1,2]],[5,10,10,5])
check_nodes([[2,-1,0,0],[-1,2,-1,0],[0,-1,2,-2],[0,0,-1,2]],[8,27,48,42])
check_nodes([[2,-1,0,0],[-1,2,-1,-1],[0,-1,2,0],[0,-1,0,2]],[8,28,8,8])
check_fundamental([[2,-1,0,0],[-1,2,-1,0],[0,-2,2,-1],[0,0,-1,2]],3,26)
# Higher rank exterior powers, spin, half-spin and exceptional
# minuscule representations. The last node is attached to branch.
-> check_orbit_module(rank,branch,bond,node,expected)
  a = []
  rank.times -> (i)
    a.push(Array.new(rank,0))
    a[i][i] = 2
    if i > 0
      j = i == rank-1 ? branch : i-1
      a[i][j] = i == rank-1 ? -bond : -1
      a[j][i] = -1
  m = check_fundamental(a,node,expected)
  if !m.minuscule
    raise "missed minuscule orbit"

check_orbit_module(9,7,1,4,252)
check_orbit_module(7,5,2,6,128)
check_orbit_module(8,5,1,7,128)
check_orbit_module(6,2,1,0,27)
check_orbit_module(7,2,1,5,56)
# Nonfundamental labels, including a weight space whose two coordinates
# require linear combinations of raising rows.
a2 = [[2,-1],[-1,2]]
adj = HighestCertificate.new(a2,[1,1],8)
if adj.model.minuscule || adj.model.weights.size != 8 || adj.model.weights.select(-> (w) w == [0,0]).size != 2
  raise "wrong adjoint multiplicities"
if adj.recovery[3][0][2] != [-1,3] || adj.recovery[3][1][1] != [2,3]
  raise "wrong raising inverse on the zero weight"
mixed = HighestCertificate.new(a2,[2,1]).model
if mixed.weights.size != 15 || mixed.weights.select(-> (w) w == [1,0]).size != 2
  raise "wrong mixed highest weight"
quartic = HighestCertificate.new([[2]],[4]).model
if quartic.weights != [[4],[2],[0],[-2],[-4]]
  raise "missed long simple string"
[[1],[-1,0],[1,0.5],[0,0]].each -> (weight)
  msg = ""
  begin
    HighestCertificate.new(a2,weight)
  rescue e
    msg = e.to_s
  expected = weight == [0,0] ? "trivial module" : "dominant integral"
  if !msg.include?(expected)
    raise "wrong rejection for weight "+weight.to_s+" "+msg

# A capped minuscule trial must stop before the orbit is materialized.
msg = ""
begin
  HighestCertificate.new(highest_cartan("A9",9),4,8)
rescue e
  msg = e.to_s
if !msg.include?("dimension exceeds 8")
  raise "missing minuscule limit"
if highest_cartan("F4",4) != [[2,-1,0,0],[-1,2,-1,0],[0,-2,2,-1],[0,0,-1,2]]
  raise "wrong F4 bond"
if highest_cartan("E6",6)[5] != [0,0,-1,0,0,2] || highest_cartan("D5",5)[4] != [0,0,-1,0,2]
  raise "wrong branch"
proof = []
adj.emit(proof,"adjoint",true)
adj.spectrum(proof,"adjoint")
if !proof.include?("-- weight 0,0 multiplicity 2") || !proof.include?("+ adjoint.table : hw.table 2 adjoint.a 1 8")
  raise "missing adjoint certificate"
<< "Fundamental paths, highest weights, recovery and dual pairings passed"
