in Tureal

# A chunk owns a rectangular set of cell indices, clipped at the grid edge.
# Reuse the list during edits. Only invalidated chunks reach the mesh builder.
+ Chunk
  ro :cells, :id, :x, :z, :radius
  rw :dirty

  -> new(grid, @id, x, z, edge)
    w = [grid.width-x,edge].min
    d = [grid.depth-z,edge].min
    @x = x + (w-1)*~0.5
    @z = z + (d-1)*~0.5
    @radius = Math.hypot(w,d)*~0.5
    @dirty = true
    @cells = []
    row = z
    while row < grid.depth && row < z + edge
      col = x
      while col < grid.width && col < x + edge
        @cells.push(row * grid.width + col)
        col += 1
      row += 1

+ Chunks
  ro :parts, :width, :depth, :changed

  -> new(grid, @edge = 8)
    raise "Chunk edge must be positive" if @edge < 1
    @width = grid.width
    @depth = grid.depth
    reset_changes()
    @columns = (@width + @edge - 1) / @edge
    @parts = []
    z = 0
    while z < @depth
      x = 0
      while x < @width
        @parts.push(Chunk.new(grid, @parts.size, x, z, @edge))
        x += @edge
      z += @edge

  -> matches(grid)
    grid.width == @width && grid.depth == @depth

  -> at(i)
    @parts[(i / @width / @edge) * @columns + (i % @width) / @edge]

  -> reset_changes
    @changed = ByteArray.new(@width*@depth)

  -> mark(i)
    at(i).dirty = true
    @changed[i] = 1

  -> invalidate(i, neighbors)
    mark(i)
    if neighbors
      mark(i-1) if i % @width > 0
      mark(i+1) if i % @width < @width - 1
      mark(i-@width) if i >= @width
      mark(i+@width) if i + @width < @width * @depth
