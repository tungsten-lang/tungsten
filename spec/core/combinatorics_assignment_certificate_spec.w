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
  count = 0
  64.times ->(masks)
    fresh = [masks % 8, masks >> 3]
    ref = scan(costs, old, fresh, x, y, 1)
    raise "wrong dependencies" if cert.invalidated_rows(fresh) != ref[0]
    expected = ref[0].size == 0 ? x : nil
    raise "wrong transfer" if cert.transfer(fresh, 1) != expected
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
