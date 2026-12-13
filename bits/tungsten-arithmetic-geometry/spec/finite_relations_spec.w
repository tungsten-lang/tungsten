use tungsten-arithmetic-geometry/finite_relations

# Test transposition on a signed combination of three matrix actions.
-> column(i, j, a, b)
  u = [[[1,2,0],[0,-1,3],[2,1,0]], [[0,1,1],[1,0,0],[2,0,1]], [[0,1,2],[0,0,1],[1,1,0]]]
  w = [2,-3,5]
  value = 0
  k = 0
  while k < u.size
    value += w[k] * u[k][i][a] * u[k][j][b]
    k += 1
  value

-> run()
  i = 0
  checked = 0
  changes = 0
  while i < 81
    x = i / 27
    y = (i / 9) % 3
    a = (i / 3) % 3
    b = i % 3
    if y < x
      actual = column(x,y,a,b)
      raise "bad reconstruction" if column(y,x,b,a) != actual
      changes += 1 if column(y,x,a,b) != actual
      checked += 1
    i += 1
  raise "transpose was unnecessary" if changes == 0
  # The grandparent defeats candidate 2. Looking at its parent alone fails.
  opt = DefectOrder.optimal_indices([[1,[]],[3,[0]],[2,[1]],[0,[1]],[0,[3]],[4,[]],[1,[2,5]]])
  if opt.size != 3 || opt[0] != 0 || opt[1] != 3 || opt[2] != 5
    raise "transitive or equal defect"
  cycle = [[0,1,0],[0,2,1],[1,2,2],[1,0,0],[2,0,1],[2,1,2]]
  raise "balanced hexagon" if LogGrid.new(3,3,3,cycle).obstruction() != nil
  raise "hexagon incidence" if LogGrid.new(3,3,3,cycle).incidence_obstruction() != nil
  path = [[0,1,0],[0,2,1],[1,2,2],[1,0,0],[2,0,1]]
  open_path = LogGrid.new(3,3,3,path)
  raise "path has a cycle" if open_path.obstruction() != nil
  gap = open_path.incidence_obstruction()
  if gap == nil || gap[0] != "missing" || gap[1] != 2 || gap[2] != 4
    raise "missing sixth edge"
  duplicate = LogGrid.new(2,1,1,[[0,0,0],[1,0,0]]).incidence_obstruction()
  raise "row collision" if duplicate == nil || duplicate[0] != "coincident"
  separate = LogGrid.new(3,3,1,[[0,0,0],[1,1,0]])
  raise "disjoint components" if separate.incidence_obstruction() != nil
  cycle[5] = [2,1,0]
  raise "unbalanced hexagon" if LogGrid.new(3,3,3,cycle).obstruction() == nil
  # Independently test all 81 three-colour squares.
  n = 0
  ok = 0
  while n < 81
    a = n / 27
    b = (n / 9) % 3
    c = (n / 3) % 3
    d = n % 3
    grid = LogGrid.new(2,2,3,[[0,0,a],[0,1,b],[1,0,c],[1,1,d]])
    good = (a == b && c == d) || (a == c && b == d)
    raise "square" if (grid.obstruction() == nil) != good
    raise "induced square" if grid.incidence_obstruction() == nil
    ok += 1 if good
    n += 1
  raise "bad square count" if ok != 15
  total = 0
  v = 0
  while v <= 512
    raise "binary bound" if LogGrid.edge_bound(v) != total
    j = v
    while j > 0
      total += j % 2
      j = j / 2
    v += 1
  raise "large bound" if LogGrid.edge_bound(2 ** 80) != (2 ** 80) * 40
  # The two middle levels of the Boolean lattice on seven letters.
  masks = []
  v = 0
  while v < 128
    j = v
    ones = 0
    while j > 0
      ones += j % 2
      j = j / 2
    masks.push(v) if ones == 3
    v += 1
  edges = []
  i = 0
  while i < masks.size
    j = 0
    while j < masks.size
      # The column is the complement of the j-th triple.
      bit = 1
      z = 0
      while z < 7
        if (masks[i] & masks[j]) == 0 && masks[i] + masks[j] + bit == 127
          edges.push([i,j,z])
        bit *= 2
        z += 1
      j += 1
    i += 1
  if edges.size != 140 || LogGrid.new(35,35,7,edges).incidence_obstruction() != nil
    raise "two middle levels"
  rejected = 0
  begin
    DefectOrder.optimal_indices([[1,[0]]])
  rescue error
    rejected += 1
  begin
    LogGrid.new(2,2,2,[[2,1,1]])
  rescue error
    rejected += 1
  raise "invalid data accepted" if rejected != 2
  << "Finite relations passed [checked] orbit entries, 81 squares, two hexagons, 140 containment edges and a defect order"

run()
