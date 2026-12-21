in Tureal

# Row-major XZ grid. The renderer and editor share the same cell identities.
+ Grid
  ro :width, :depth, :tiles, :heights

  -> .limit
    128

  -> new(@width, @depth, fill = ".")
    raise "Invalid grid size" if @width < 1 || @depth < 1 || @width > Grid.limit || @depth > Grid.limit
    @tiles = Array.new(@width * @depth, fill)
    @heights = Array.new(@width * @depth, 0)

  -> count
    @width * @depth

  -> index(x, z)
    return -1 if x < 0 || x >= @width || z < 0 || z >= @depth
    z * @width + x

  -> neighbors(i)
    result = []
    result.push(i - 1) if i % @width > 0
    result.push(i + 1) if i % @width < @width - 1
    result.push(i - @width) if i >= @width
    result.push(i + @width) if i + @width < count()
    result

  -> around(center, radius)
    cells = []
    dz = -radius
    while dz <= radius
      dx = -radius
      while dx <= radius
        i = index(center % @width + dx, center / @width + dz)
        cells.push(i) if i >= 0 && dx * dx + dz * dz <= radius * radius
        dx += 1
      dz += 1
    cells

  -> region(seed)
    seen = Array.new(count(), false)
    seen[seed] = true
    cells = [seed]
    cursor = 0
    while cursor < cells.size
      neighbors(cells[cursor]).each ->(n)
        if !seen[n] && @tiles[n] == @tiles[seed]
          seen[n] = true
          cells.push(n)
      cursor += 1
    cells

# Bucketed Dijkstra. Zero cost blocks entry. Positive integer costs belong
# to the destination cell. A single search serves every hover until movement.
+ Routes
  ro :distance, :parent, :reached

  # For minimum-crossing maps, free entry is allowed and -1 blocks.
  -> new(grid, origin, costs, budget, allow_free = false)
    raise "Invalid origin" if origin < 0 || origin >= grid.count
    raise "Invalid movement budget" if budget < 0 || budget > grid.count * 16
    @distance = Array.new(grid.count, -1)
    @reached = []
    @parent = Array.new(grid.count, -1)
    @distance[origin] = 0
    buckets = {}
    buckets[0] = [origin]
    d = 0
    while d <= budget
      if buckets.has_key?(d)
        # Free steps add more cells to this bucket while we consume it.
        frontier = buckets[d]
        cursor = 0
        while cursor < frontier.size
          i = frontier[cursor]
          cursor += 1
          grid.neighbors(i).each ->(n)
            step = costs[n]
            total = d + step
            if (step > 0 || (allow_free && step == 0)) && total <= budget && @distance[n] == -1
              @distance[n] = total
              @reached.push(n)
              @parent[n] = i
              buckets[total] = [] if !buckets.has_key?(total)
              buckets[total].push(n)
      d += 1

  -> path(target)
    result = []
    return result if target < 0 || target >= @parent.size
    i = target
    while @parent[i] >= 0
      result.push(i)
      i = @parent[i]
    result.reverse

# Earliest arrivals under a time-dependent cost of entering a cell.
# The callback sees (destination, earliest departure) and returns the
# first legal finish time, including any wait, or -1 if impassable.
# Each cell's finish must be nondecreasing with departure, and independent
# of which neighbor it came from. The first settled neighbor therefore
# offers its earliest arrival. Time is in whole simulation ticks.
+ TimedRoutes
  ro :arrival, :parent

  -> new(@grid)
    @arrival = []
    @parent = []

  -> search(origin,start,deadline,&)
    grid = @grid
    raise "Invalid origin" if origin < 0 || origin >= grid.count
    raise "Invalid time window" if start < 0 || deadline < start || deadline-start > 65535
    @arrival = Array.new(grid.count,-1)
    @parent = Array.new(grid.count,-1)
    @arrival[origin] = start
    buckets = Array.new(deadline-start+1,nil)
    buckets[0] = [origin]
    pending = 1
    time = start
    while pending > 0
      row = buckets[time-start]
      if row != nil
        pending -= row.size
        j = 0
        while j < row.size
          at = row[j]
          neighbors = grid.neighbors(at)
          k = 0
          while k < neighbors.size
            cell = neighbors[k]
            if @arrival[cell] < 0
              finish = yield cell,time
              if finish != -1 && finish <= deadline
                raise "Expected a later arrival" if finish <= time
                @arrival[cell] = finish
                @parent[cell] = at
                bucket = finish-start
                buckets[bucket] = [] if buckets[bucket] == nil
                buckets[bucket].push(cell)
                pending += 1
            k += 1
          j += 1
      time += 1

  -> path(target)
    result = []
    return result if target < 0 || target >= @parent.size
    i = target
    while @parent[i] >= 0
      result.push(i)
      i = @parent[i]
    result.reverse
