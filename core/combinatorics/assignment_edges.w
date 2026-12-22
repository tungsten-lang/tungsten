# A read-only view of sparse assignment costs in sorted adjacency lists.
# Each edge is [row, column, cost, ...]. The caller keeps the edge rows
# and these three fields unchanged while the view or a certificate lives.
# A graph can have trailing rows outside the assignment (e.g. a sink).
+ AssignmentEdges
  ro :height, :width, :first

  -> new(edges, height, width, first = 0)
    if !Assignment.integer?(height) || !Assignment.integer?(width) || height < 1 || height > edges.size || width < height
      raise "invalid sparse assignment dimensions"
    if !Assignment.integer?(first) || (first != 0 && first != 1)
      raise "assignment columns must start at zero or one"
    @height = height
    @width = width
    @first = first
    @edges = edges
    @domains = []
    i = 0
    while i < height
      bits = 0
      last = first - 1
      arcs = edges[i]
      k = 0
      while k < arcs.size
        e = arcs[k]
        if e.size < 3 || e[0] != i || !Assignment.integer?(e[1]) || !Assignment.integer?(e[2])
          raise "invalid assignment edge"
        j = e[1]
        if j <= last || j >= first + width
          raise "expected distinct sorted assignment columns in range"
        bits |= 1 << j
        last = j
        k += 1
      @domains.push(bits)
      i += 1

  -> domains
    @domains.dup

  -> contains?(i, mask)
    (mask & @domains[i]) == mask

  # Binary search for an individual reopened or matched edge.
  -> cost(i, j)
    arcs = @edges[i]
    lo = 0
    hi = arcs.size
    while lo < hi
      mid = (lo + hi) >> 1
      edge = arcs[mid]
      return edge[2] if edge[1] == j
      if edge[1] < j
        lo = mid + 1
      else
        hi = mid
    raise "missing assignment edge"

  # Scan only existing edges. A failed floor test is final for this row.
  -> row_minimum(i, mask, columns, floor)
    arcs = @edges[i]
    best = nil
    k = 0
    while k < arcs.size
      edge = arcs[k]
      k += 1
      j = edge[1]
      if (mask & (1 << j)) != 0
        price = edge[2] - columns[j]
        return nil if price < floor
        best = price if best == nil || price < best
    best
