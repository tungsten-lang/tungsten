use ../lib/satori

# Generate the finite orbit in simple coordinates, with no bracket
# search. Feed only the reflection action and coroot evaluations back
# to the classifier. It must reconstruct the coordinates and heights.
+ DiagramOrbit < DerivationRoots
  -> new(rank, branch, bond, forward, backward, limit)
    init_roots()
    @pairings = []
    rank.times -> (i)
      row = Array.new(rank,0)
      row[i] = 2
      @cartan.push(row)
      @simple.push(i)
      @coroots.push(i)
      @reflections.push({})
    rank.times -> (i)
      if i > 0
        j = i == rank-1 && branch != nil ? branch : i-1
        @cartan[i][j] = i == bond ? -backward : -1
        @cartan[j][i] = i == bond ? -forward : -1
      seed = Array.new(rank,0)
      seed[i] = 1
      insert(seed,limit)
    k = 0
    while k < @roots.size
      col = @weights[k]
      entries = []
      @cartan.each_with_index -> (row,i)
        value = 0
        row.each_with_index -> (v,j) value += v*col[j][0]
        entries.push([value,1])
        image = col.map(-> (q) q[0])
        image[i] -= value
        @reflections[i][k] = insert(image,limit)
      @pairings.push(entries)
      k += 1
    if @roots.size != limit
      raise "incomplete root orbit"

  -> insert(values,limit)
    key = values.join(",")
    if @by_weight[key] == nil
      k = @roots.size
      if k >= limit
        raise "unexpectedly large root orbit"
      @roots.push(k)
      @weights.push(values.map(-> (v) [v,1]))
      @by_weight[key] = k
    @by_weight[key]

  -> evaluate(i,k)
    @pairings[k][i]

# Change the positive chamber by a product of simple reflections.
# Give the actual basis finder only a reversed list of roots in a
# sheared coordinate system. The first evaluation is the signed height.
+ HiddenChamber < DerivationRoots
  -> new(sys)
    init_roots()
    @diagonal = sys.simple.dup()
    @roots = sys.roots.reverse()
    @weights = Array.new(@roots.size,nil)
    expected = []
    sys.roots.each -> (k)
      j = k
      sys.reflections.each -> (perm) j = perm[j]
      if sys.simple.include?(k)
        expected.push(j)
      row = sys.weights[k].dup()
      value = Q_ZERO
      row.each -> (q) value = q_add(value,q)
      row[0] = value
      @weights[j] = row
      @by_weight[row.to_s] = j
    positives()
    if @simple.size != expected.size || !expected.all?(-> (j) @simple.include?(j))
      raise "did not recover simple roots in the hidden chamber"

-> check_orbit(label,rank,count,branch = nil,bond = nil,a = 1,b = 1)
  sys = DiagramOrbit.new(rank,branch,bond,a,b,count)
  sys.diagram()
  HiddenChamber.new(sys)
  if sys.kind != label || sys.heights.size != rank || sys.chain.size != rank
    raise "wrong finite diagram " + label
  census = CartanInventory.new(sys)
  fundamental = !label.starts_with?("A") && !label.starts_with?("C") && label != "B2"
  if (census.node != nil) != fundamental || census.rows.size != count
    raise "wrong fundamental adjoint " + label
  lines = []
  census.emit(lines,"probe")
  script = lines.join("\n")
  if !script.contains?("+ probe.rootCensus : diagram.Count ") || script.contains?("+ probe.fundamentalAdjoint : diagram.Action ") != fundamental
    raise "missing quotient certificate " + label
  if !script.contains?("+ probe.serre : diagram.Serre "+rank.to_s+" probe.rootEntries probe.serreOrders")
    raise "missing ordered Serre exponents " + label
  if label == "A2" || label == "C5" || label == "D6"
    model = FundamentalModule.new(sys.cartan,0).build()
    proof = []
    census.minuscule(proof,"probe",0,model.weights)
    census.pairing(proof,"probe",0,model)
    text = proof.join("\n")
    if !text.contains?("+ probe.rep1Descent : diagram.Descends ") || !text.contains?("probe.rep1Labels probe.rep1Short probe.rep1Form")
      raise "missing minuscule descent " + label
  signed = label.starts_with?("B") || label.starts_with?("C") || label.starts_with?("D")
  if script.contains?("+ probe.signed : diagram.Signed ") != signed
    raise "wrong signed presentation " + label
  census.edges.each_with_index -> (row,k)
    if k >= rank && !row.any?(-> (b) b < k)
      raise "unreachable inventory row"
  layers = []
  if label.starts_with?("A") || label.starts_with?("B") || label.starts_with?("C") || label.starts_with?("D")
    rank.times -> (i)
      slope = label.starts_with?("A") ? 2 : 4
      layers.push(slope*i+(label.starts_with?("D") ? 0 : 2))
    hit = {}
    sys.inventory.each -> (layer)
      layer.each -> (k) hit[k] = true
    if hit.size != count
      raise "missing actual roots " + label
  if sys.inventory.map(-> (layer) layer.size) != layers
    raise "wrong root inventory " + label
  sys

-> check_pairing(sys,i,sign)
  model = FundamentalModule.new(sys.cartan,i).build()
  lines = []
  CartanInventory.new(sys).pairing(lines,"test",i,model)
  if !lines.join("\n").contains?("Color ("+sign.to_s+") "+i.to_s)
    raise "wrong pairing sign"

check_pairing(check_orbit("B3",3,18,nil,2,1,2),2,1)
check_pairing(check_orbit("C3",3,18,nil,2,2,1),0,-1)
check_pairing(check_orbit("D4",4,24,1),3,1)
check_pairing(check_orbit("A3",3,12),0,0)

check_orbit("A1",1,2)
check_orbit("A5",5,30)
check_orbit("B2",2,8,nil,1,2,1)
check_orbit("B5",5,50,nil,4,1,2)
check_orbit("C5",5,50,nil,4,2,1)
check_orbit("G2",2,12,nil,1,3,1)
check_orbit("F4",4,48,nil,2,2,1)
check_orbit("D6",6,60,1)
check_orbit("E6",6,72,2)
check_orbit("E7",7,126,2)
check_orbit("E8",8,240,2)

check_orbit("A9",9,90)
check_orbit("B7",7,98,nil,6,1,2)
check_orbit("C8",8,128,nil,7,2,1)
fork = check_orbit("D8",8,112,5)
damaged = fork.root_heights()
damaged[0] = damaged[1]
rejected = false
begin
  fork.classical_inventory(damaged)
rescue err
  rejected = err.to_s.starts_with?("roots: classical coordinate")
if !rejected
  raise "accepted a duplicate replacing a missing classical root"
bad = check_orbit("A2",2,6)
bad.reflections[0][0] = 0
rejected = false
begin
  bad.root_heights()
rescue err
  rejected = err.to_s.starts_with?("roots: inconsistent reflection paths")
if !rejected
  raise "accepted inconsistent transport around a reflection cycle"
<< "Dynkin families and reflection orbit checks passed"
