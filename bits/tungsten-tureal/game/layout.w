in Tidelight

# Sample on a tile lattice anchored at the first corner. Occupied cells
# leave holes in the pattern, never shifting the rest of the row or ring.
+ ObjectLayout
  ro :cells, :occupied, :last

  -> .modes
    ["Row","Grid","Ring"]

  -> new(level,mode,spacing,first,@last)
    @cells = []
    @occupied = []
    grid = level.grid
    return if @last < 0 || @last >= grid.count
    first = @last if first < 0
    raise "Invalid layout" if first >= grid.count || spacing < 1 || spacing > 4 || !ObjectLayout.modes.include?(mode)
    x = first%grid.width
    z = first / grid.width
    dx = @last%grid.width-x
    dz = @last / grid.width-z
    if first == @last
      include_cell(level,first)
    elsif mode == "Row"
      # One sample per major-axis step. Interpolate absolute positions to
      # round half-tile ties the same way in both directions.
      n = [dx.abs,dz.abs,1].max
      j = 0
      while j <= n
        a = (2*(x*n+j*dx)+n) / (2*n)
        b = (2*(z*n+j*dz)+n) / (2*n)
        include_cell(level,grid.index(a,b))
        j += spacing
    else
      w = dx.abs / spacing+1
      h = dz.abs / spacing+1
      sx = dx < 0 ? -spacing : spacing
      sz = dz < 0 ? -spacing : spacing
      h.times ->(r)
        w.times ->(c)
          if mode == "Grid" || rim(c,r,w,h)
            include_cell(level,grid.index(x+c*sx,z+r*sz))

  # Edge pixels of the ellipse inscribed in the sample rectangle.
  # The farthest of four neighbors determines whether this is an edge.
  -> rim(x,z,w,h)
    dx = (2*x+1-w).abs
    dz = (2*z+1-h).abs
    distance = dx*dx*h*h+dz*dz*w*w
    limit = w*w*h*h
    distance <= limit && (distance+4*(dx+1)*h*h > limit || distance+4*(dz+1)*w*w > limit)

  -> include_cell(level,i)
    if level.props[i] == nil
      @cells.push(i)
    else
      @occupied.push(i)
