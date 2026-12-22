use combinatorics

-> check(name, ok)
  raise "FAIL " + name if !ok
  << "PASS " + name

# Independent full scans of every fresh cell, without a paired matching,
# bit differences or any early exits. Include the empty forced row.
-> scan(costs, old, fresh, x, y, bound)
  invalid = []
  z = x.dup
  value = bound
  i = 0
  while i < costs.size
    best = nil
    j = 0
    while j < y.size
      if (fresh[i] & (1 << j)) != 0
        price = costs[i][j] - y[j]
        best = price if best == nil || price < best
      j += 1
    invalid.push(i) if best != nil && x[i] > best
    if fresh[i] != old[i]
      z[i] = best
      value += best - x[i] if best != nil
    i += 1
  [invalid, z, value]

-> exhaustive()
  costs = [[1, 6, -6], [-5, 3, 6]]
  old = [3, 6]
  x = [3, 2]
  y = [-2, 0, -1]
  cert = AssignmentCertificate.new(costs, old, x, y, 1)
  graph = AssignmentEdges.new([[[0, 0, 1], [0, 1, 6], [0, 2, -6]], [[1, 0, -5], [1, 1, 3], [1, 2, 6]]], 2, 3)
  edges = AssignmentCertificate.new(graph, old, x, y, 1)
  count = 0
  64.times ->(masks)
    fresh = [masks % 8, masks >> 3]
    ref = scan(costs, old, fresh, x, y, 1)
    raise "wrong dependencies" if cert.invalidated_rows(fresh) != ref[0]
    raise "wrong edge dependencies" if edges.invalidated_rows(fresh) != ref[0]
    expected = ref[0].size == 0 ? x : nil
    raise "wrong transfer" if cert.transfer(fresh, 1) != expected
    raise "wrong edge transfer" if edges.transfer(fresh, 1) != expected
    raise "inflated saved bound" if cert.transfer(fresh, 2) != nil
    2.times ->(v)
      3.times ->(a)
        3.times ->(b)
          p = [a, b]
          if a != b && (fresh[1 - v] & (1 << p[1 - v])) != 0
            [-1, 0, 1].each ->(step)
              limit = ref[2] + step
              result = cert.reprice(fresh, p, v, limit)
              accept = fresh[v] != 0 && step <= 0
              raise "wrong cutoff" if result != (accept ? ref[1] : nil)
              raise "wrong sparse cutoff" if edges.reprice(fresh, p, v, limit) != result
              count += 1
          if a != b && (fresh[0] & (1 << a)) != 0 && (fresh[1] & (1 << b)) != 0
            raise "unsound bound" if ref[2] > costs[0][a] + costs[1][b]
  count

check("all 64 masks and 1152 rectangular cutoff decisions", exhaustive() == 1152)

a = Assignment.minimize([[4, 1, 3], [2, 0, 5], [3, 2, 2]])
cert = a.certificate
check("assignment snapshot", cert.bound == 5 && cert.dual_objective == 5)
check("only deletions", cert.invalidated_rows([1, 7, 7]) == [])
check("forced departure can gain", cert.reprice([1, 7, 7], a.assigned, 0, 6) == [4, 2, 2])

# One reopened edge loses two units, a tighter departure pays for it.
scale = (1 ## big) << 86
matrix = [[0, 5 * scale], [-2 * scale, 0]]
mask = [3, 2]
x = [-scale, -scale]
y = [scale, scale]
signed = AssignmentCertificate.new(matrix, mask, x, y, -scale)
matrix[1][0] = 100
mask[1] = 3
x[0] = 0
y[1] = 0
copy = signed.transfer([1, 2], -scale)
copy[0] = 0
check("defensive copies", signed.row_potential == [-scale, -scale] && signed.column_potential == [scale, scale])
check("reopened edge outside departure", signed.invalidated_rows([2, 3]) == [1])
check("infeasible transfer", signed.transfer([2, 3], -scale) == nil)
check("signed square equality", signed.reprice([2, 3], [0, 1], 0, 2 * scale) == [4 * scale, -3 * scale])
check("saved discount survives repricing", signed.reprice([2, 3], [0, 1], 0, 3 * scale) == nil)

wide = Array.new(74, 1)
wide[73] = -2
high = 1 << 73
many = AssignmentCertificate.new([wide], [1], [1], Array.new(74, 0))
check("wide masks", many.invalidated_rows([1 | high]) == [0] && many.reprice([high], [73], 0, -2) == [-2])

-> rejects(kind)
  begin
    c = AssignmentCertificate.new([[0, 1], [1, 0]], nil, [0, 0], [0, 0])
    if kind == 0
      c.reprice([3, 3], [1, 1], 0, 0)
    elsif kind == 1
      c.reprice([3, 1], [0, 1], 0, 0)
    elsif kind == 2
      c.transfer([3, 4], 0)
    elsif kind == 3
      c.invalidated_rows([3, -1])
    elsif kind == 4
      AssignmentCertificate.new([[1, 1]], nil, [0], [1, 1])
    elsif kind == 5
      AssignmentCertificate.new([[1]], nil, [2], [0])
    elsif kind == 6
      AssignmentCertificate.new([[1]], nil, [0], [0], 1)
    elsif kind == 7
      c.reprice([3, 3], [0, 2], 0, 0)
    elsif kind == 8
      c.transfer([1], 0)
    else
      c.reprice([3, 3], [0, 1], -1, 0)
  rescue e
    return true
  false

10.times ->(kind)
  raise "bad input accepted" if !rejects(kind)
<< "PASS invalid inputs"

# A sink is outside the row range. Index zero is scratch space and
# never contributes to the objective. The graph has a hole in row 1.
arcs = [[[0, 1, 0, "path"], [0, 2, 5]], [[1, 2, 0]], []]
view = AssignmentEdges.new(arcs, 2, 2, 1)
borrowed = AssignmentCertificate.new(view, nil, [0, 0], [99, 0, 0])
check("one-based objective and default domains", borrowed.bound == 0 && view.domains == [6, 4])
check("one-based departure", borrowed.reprice([4, 4], [1, 2], 0, 5) == [5, 0])
sparse_wide = AssignmentEdges.new([[[0, 0, 1], [0, 73, -2]]], 1, 74)
far = AssignmentCertificate.new(sparse_wide, [1], [1], Array.new(74, 0))
check("sparse wide masks", far.invalidated_rows([high]) == [0] && far.reprice([high], [73], 0, -2) == [-2])

-> bad_edges(view, cert, kind)
  begin
    if kind == 0
      cert.transfer([6, 6], 0)
    elsif kind == 1
      cert.transfer([7, 4], 0)
    elsif kind == 2
      cert.reprice([6, 4], [0, 2], 0, 0)
    elsif kind == 3
      AssignmentEdges.new([[[0, 1, 1], [0, 1, 2]]], 1, 2)
    elsif kind == 4
      AssignmentEdges.new([[[0, 1, 1], [0, 0, 0]]], 1, 2)
    elsif kind == 5
      AssignmentEdges.new([[[1, 1, 1]]], 1, 2)
    elsif kind == 6
      AssignmentCertificate.new(view, nil, [1, 0], [0, 0, 0])
    elsif kind == 7
      cert.reprice([6, 4], [2, 1], 1, 0)
    else
      AssignmentEdges.new([[[0, 2, 1]]], 1, 2)
  rescue e
    return true
  false

9.times ->(kind)
  raise "invalid sparse input accepted" if !bad_edges(view, borrowed, kind)
<< "PASS invalid sparse inputs"

# Inherit only already proved inequalities on one graph. A failure
# after a valid first row must not publish a partial transfer.
dag = AssignmentEdges.new([[[0, 0, 0], [0, 1, 5]], [[1, 0, -2], [1, 1, 0]]], 2, 2)
old = AssignmentCertificate.new(dag, [1, 2], [-1, 0], [0, 0])
check("failed extension", old.transfer([3, 3], -1, true) == nil)
check("no partial publication", old.pending_masks(dag, [3, 3], [-1, 0], [0, 0]) == [2, 1])
check("successful extension", old.transfer([3, 2], -1, true) == [-1, 0])
check("union retains covered cells", old.pending_masks(dag, [3, 3], [-1, 0], [0, 0]) == [0, 1])
check("rising row and column", old.pending_masks(dag, [3, 3], [0, 0], [0, 1]) == [3, 3])
check("repricing uses original domain", old.reprice([3, 3], [0, 1], 0, -2) == [0, -2])
child = AssignmentCertificate.new(dag, [3, 2], [-2, 0], [0, -1], -3, old)
grandchild = AssignmentCertificate.new(dag, [2, 2], [-3, -1], [0, -2], -6, child)
check("successive restrictions", grandchild.transfer([2, 2], -6) == [-3, -1])

-> accepted_snapshot(graph, prior, allowed, x, y, bound = nil)
  begin
    c = AssignmentCertificate.new(graph, allowed, x, y, bound, prior)
  rescue e
    return false
  true

other = AssignmentEdges.new([[[0, 0, -9]], [[1, 1, 0]]], 2, 2)
check("different graph cannot inherit", !accepted_snapshot(other, old, [1, 2], [-1, 0], [0, 0]))
check("new objective still checked", !accepted_snapshot(dag, old, [3, 2], [-2, 0], [0, -1], -1))
check("one-based scratch excluded", borrowed.pending_masks(view, [6, 4], [0, 0], [999, 0, 0]) == [0, 0])
check("no omitted edge inheritance", !accepted_snapshot(view, borrowed, [6, 6], [0, 0], [999, 0, 0]))
check("wide column rise", far.pending_masks(sparse_wide, [1 | high], [1], Array.new(74, 0)) == [high])

# Independently enumerate every 2x2 mask and signed price vector.
-> verify_inheritance(graph, prior)
  costs = [[0, 5], [-2, 0]]
  passed = 0
  16.times ->(m)
    masks = [m & 3, m >> 2]
    81.times ->(k)
      x = [k % 3 - 1, (k / 3) % 3 - 1]
      y = [(k / 9) % 3 - 1, (k / 27) % 3 - 1]
      valid = true
      2.times ->(i)
        2.times ->(j)
          if (masks[i] & (1 << j)) != 0 && x[i] + y[j] > costs[i][j]
            valid = false
      if accepted_snapshot(graph, prior, masks, x, y) != valid
        raise "inherited validation disagrees with full scan"
      passed += 1
  passed

check("1296 inherited domains and prices agree with full scans", verify_inheritance(dag, old) == 1296)

# Branch a snapshot in two directions. Direct evidence on one child
# must not leak to the other or alter the parent's repricing domain.
-> rejects_write(vector)
  begin
    vector[0] = 999
  rescue e
    return true
  false

-> rejects_mutable_extension(snapshot)
  begin
    snapshot.transfer([3, 2], -1, true)
  rescue e
    return true
  false

input_rows = [-1, 0]
input_columns = [0, 0]
input_masks = [1, 2]
root = AssignmentCertificate.persistent(dag, input_masks, input_rows, input_columns)
input_rows[0] = 20
input_columns[1] = 20
input_masks[0] = 3
check("mutable inputs isolated", root.same_domain?([1, 2], 1, 2) && root.row_potential == [-1, 0] && root.column_potential == [0, 0])
check("immutable outputs", rejects_write(root.row_potential) && rejects_write(root.column_potential) && rejects_write(root.transfer([1, 2], -1)))
check("persistent cache cannot be mutated", rejects_mutable_extension(root))
left = root.extend([0, 2], -1, 0, 3)
right = root.extend([1, 2], -1)
check("only changed domains branch", right == root && left != root && left.extend([3, 2], -1) == left)
check("independent coverage", left.pending_masks(dag, [3, 3], [-1, 0], [0, 0]) == [0, 1] && right.pending_masks(dag, [3, 3], [-1, 0], [0, 0]) == [2, 1])
check("failed extension has no side effects", root.extend([3, 3], -1) == nil && root.same_domain?([1, 2], 1, 2))
repair = root.reprice([1, 3], [0, 1], 0, -2, 3)
check("immutable changed rows", repair == [0, -2] && rejects_write(repair) && root.row_potential == [-1, 0])
check("retain original domain for repair", left.reprice([3, 3], [0, 1], 0, -2) == nil)
child2 = AssignmentCertificate.persistent(dag, [2, 2], repair, left.column_potential, -2, left)
check("frozen inherited prices", child2.transfer([2, 2], -2) == repair && rejects_write(child2.row_potential))

# Compare every forced-row override to materializing the same mask.
-> check_overrides(graph, root)
  count = 0
  16.times ->(m)
    fresh = [m & 3, m >> 2]
    2.times ->(v)
      base = fresh.dup
      base[v] = 3 - fresh[v]
      before = base.dup
      direct = root.transfer(fresh, -1)
      raise "different direct lookup" if root.transfer(base, -1, false, v, fresh[v]) != direct
      next_version = root.extend(base, -1, v, fresh[v])
      raise "different coverage" if (next_version == nil) != (direct == nil)
      if (fresh[1 - v] & (1 << (1 - v))) != 0
        [-4, -2, 0, 2].each ->(limit)
          a = root.reprice(fresh, [0, 1], v, limit)
          b = root.reprice(base, [0, 1], v, limit, fresh[v])
          raise "different override" if a != b
          count += 1
      raise "mutated domain" if base != before
  count

check("forced mask overrides", check_overrides(dag, root) == 64)

# All mask pairs, two different bases for the updates, including a
# failed later row and cutoffs on either side of the saved objective.
-> compare_extensions(graph, flat, blocks)
  count = 0
  16.times ->(m)
    masks = [m & 3, m >> 2]
    2.times ->(v)
      probe = masks.dup
      probe[v] = 3 - masks[v]
      [-2, -1, 0].each ->(limit)
        ref = flat.extend(masks, limit)
        [flat.extend_once(probe, limit, v, masks[v]), blocks.extend_once(probe, limit, v, masks[v]), blocks.extend(probe, limit, v, masks[v])].each ->(child)
          raise "acceptance changed" if (child == nil) != (ref == nil)
          if child != nil
            raise "wrong union" if !child.same_domain?([masks[0] | 1, 2], 1, masks[1] | 2)
            raise "different price" if child.row_potential != ref.row_potential || child.bound != ref.bound
            raise "wrong next check" if child.pending_masks(graph, [3, 3], [0, 0], [0, 0]) != ref.pending_masks(graph, [3, 3], [0, 0], [0, 0])
          count += 1
  count

paged = AssignmentCertificate.persistent_rows(dag, [3, 2], [-1, 0], [0, 0], nil, nil, 0, 1)
check("row extension matches full validation", compare_extensions(dag, root, paged) == 288)
check("paged repairs match materialized rows", check_overrides(dag, paged) == 64)
check("paged dependencies", paged.invalidated_rows([3, 3]) == [1])
check("paged cutoff and unchanged union", paged.extend_once([3, 2], 0) == nil && paged.extend_once([1, 2], -1) == paged)

-> row_block_checks()
  arcs = []
  masks = []
  11.times ->(i)
    arcs.push([[i, 0, 0], [i, 1, i == 10 ? -1 : 1]])
    masks.push(1)
  g = AssignmentEdges.new(arcs, 11, 11)
  prices = Array.new(11, 0)
  a = AssignmentCertificate.persistent_rows(g, masks, prices, prices)
  masks[1] = 3
  masks[2] = 3
  masks[4] = 0
  b = AssignmentCertificate.persistent_rows(g, masks, prices, prices, 0, a)
  masks[4] = 1
  raise "mutable mask alias" if !b.same_domain?(masks, 4, 0)
  raise "unfrozen child" if !rejects_write(b.pages) || !rejects_write(b.pages[0]) || !rejects_write(b.pages[1])
  masks[10] = 3
  raise "partial growth escaped" if a.extend_once(masks, 0) != nil || b.extend_once(masks, 0) != nil
  masks[10] = 1
  child = b.extend_once(masks, 0)
  sibling = a.extend_once(masks, 0, 1, 1)
  raise "lost earlier updates" if !child.same_domain?(masks, 4, 1) || !sibling.same_domain?(masks, 1, 1)
  raise "changed root" if a.pages[0] != [1, 1, 1, 1] || b.pages[1][0] != 0
  raise "unfrozen shared block" if !rejects_write(child.pages[2]) || !rejects_write(child.pages[1])
  # Rising prices must invalidate the saved checks even on shared masks.
  prices[0] = 1
  begin
    AssignmentCertificate.persistent_rows(g, masks, prices, Array.new(11, 0), nil, child)
  rescue e
    return true
  false

check("isolated siblings, failed late row, tail block, rising price", row_block_checks())

-> rejected_extension(graph, candidate, kind)
  begin
    if kind == 0
      candidate.extend_once([1, 2], -1, 0, 4)
    elsif kind == 1
      candidate.extend_once([1, 2], -1, 2, 1)
    elsif kind == 2
      candidate.extend_once([1], -1)
    elsif kind == 3
      other = AssignmentEdges.new([[[0, 0, 0], [0, 1, 5]], [[1, 0, -2], [1, 1, 0]]], 2, 2)
      AssignmentCertificate.persistent_rows(other, [1, 2], [-1, 0], [0, 0], nil, candidate)
    else
      ordinary = AssignmentCertificate.new(graph, [1, 2], [-1, 0], [0, 0])
      ordinary.extend_once([3, 2], -1)
  rescue e
    return true
  false

5.times ->(kind)
  raise "accepted invalid extension" if !rejected_extension(dag, paged, kind)
check("extension rejects invalid masks, changed views and mutable parents", paged.same_domain?([1, 2], 0, 1))
