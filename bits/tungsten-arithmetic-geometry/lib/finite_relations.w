# Each entry consists of an integer defect and indices of larger candidates.
# List larger candidates first. Edges must generate strict inclusion on the
# supplied candidates. Correctness for the underlying variety also requires
# that every optimum was included in the first place.
+ DefectOrder
  -> .optimal_indices(rows)
    best = []
    result = []
    rows.each -> (row)
      if row.size != 2 || !row[0].is_a?(Integer) || row[0] < 0
        raise "expected a natural defect and a list of parents"
      low = row[0]
      accept = true
      row[1].each -> (parent)
        if !parent.is_a?(Integer) || parent < 0 || parent >= best.size
          raise "expected an earlier parent index"
        accept = false if best[parent] <= row[0]
        low = best[parent] if best[parent] < low
      result.push(best.size) if accept
      best.push(low)
    result

# Nonzero products in a proposed logarithm grid are labelled by projective
# class. Each edge [row, col, label] must have potential difference +1 in
# that label and zero in the others. Equivalently, every alternating cycle
# has the same multiset of labels on each side.
+ LogGrid
  # Cumulative binary digit count. Remove blocks starting at the
  # highest set bit. A full 2^j block has j * 2^(j-1) ones.
  -> .edge_bound(vertices)
    if !vertices.is_a?(Integer) || vertices < 0
      raise "expected a nonnegative vertex count"
    size = 1 ## int
    j = 0
    while size <= vertices
      size = (size ## int) * 2
      j += 1
    n = vertices
    bound = 0 ## int
    while n > 0
      size = size / 2
      j -= 1
      if n >= size
        n -= size
        block = (size ## int) * j / 2
        bound = (bound ## int) + (block ## int)
        bound = (bound ## int) + (n ## int)
    bound

  -> new(rows, cols, labels, edges)
    if !rows.is_a?(Integer) || !cols.is_a?(Integer) || !labels.is_a?(Integer) || rows < 0 || cols < 0 || labels < 0
      raise "expected nonnegative sizes"
    @rows = rows
    @labels = labels
    @adj = []
    i = 0
    while i < rows + cols
      @adj.push([])
      i += 1
    edges.each -> (e)
      if e.size != 3 || !e[0].is_a?(Integer) || !e[1].is_a?(Integer) || !e[2].is_a?(Integer)
        raise "expected a row, column and label"
      if e[0] < 0 || e[0] >= rows || e[1] < 0 || e[1] >= cols || e[2] < 0 || e[2] >= labels
        raise "edge out of range"
      j = rows + e[1]
      @adj[e[0]].push([j, e[2], 1])
      @adj[j].push([e[0], e[2], -1])

  # A failing [label, from, to] gives the first violated constraint.
  # Propagate one coordinate at a time for linear auxiliary space.
  -> obstruction()
    scan(false)

  # In the full incidence model distinct vertices on a side have distinct
  # potential vectors within each component. Every comparable row-column
  # pair must be an edge. Store all coordinates only for this stronger test.
  -> incidence_obstruction()
    scan(true)

  -> scan(full)
    return nil if @labels == 0
    coords = []
    root = []
    i = 0
    while i < @adj.size
      root.push(i)
      i += 1
    label = 0
    while label < @labels
      pot = []
      i = 0
      while i < @adj.size
        pot.push(nil)
        i += 1
      i = 0
      while i < @adj.size
        if pot[i] == nil
          pot[i] = 0
          queue = [i]
          k = 0
          while k < queue.size
            u = queue[k]
            j = 0
            while j < @adj[u].size
              step = @adj[u][j]
              v = step[0]
              expected = pot[u]
              expected += step[2] if step[1] == label
              if pot[v] == nil
                pot[v] = expected
                root[v] = i
                queue.push(v)
              elsif pot[v] != expected
                return [label, u, v]
              j += 1
            k += 1
        i += 1
      coords.push(pot) if full
      label += 1
    return nil if !full
    i = 0
    while i < @adj.size
      j = i + 1
      while j < @adj.size
        if root[i] == root[j]
          le = true
          ge = true
          label = 0
          while label < @labels
            le = false if coords[label][i] > coords[label][j]
            ge = false if coords[label][i] < coords[label][j]
            label += 1
          if i >= @rows || j < @rows
            return ["coincident", i, j] if le && ge
          elsif le
            k = 0
            while k < @adj[i].size && @adj[i][k][0] != j
              k += 1
            return ["missing", i, j] if k == @adj[i].size
        j += 1
      i += 1
    nil
