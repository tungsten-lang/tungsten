in Tureal

# Parameterize the ray by height. The closest intersection is the one
# with the largest Y because the orthographic camera looks down.
+ Sightline
  ro :x, :z, :dx, :dz, :height

  -> new(@x,@z,@dx,@dz)
    @height = -~1.0

  # Clip the height interval [0,top] to both horizontal slabs of a column.
  -> column(cx,cz,top)
    lo = ~0.0
    hi = top
    if @dx.abs < ~0.00000001
      return -~1.0 if (@x-cx).abs > ~0.5
    else
      mid = (cx-@x)/@dx
      radius = ~0.5/@dx.abs
      lo = mid-radius if mid-radius > lo
      hi = mid+radius if mid+radius < hi
    if @dz.abs < ~0.00000001
      return -~1.0 if (@z-cz).abs > ~0.5
    else
      mid = (cz-@z)/@dz
      radius = ~0.5/@dz.abs
      lo = mid-radius if mid-radius > lo
      hi = mid+radius if mid+radius < hi
    hi >= lo ? hi : -~1.0

  -> terrain(grid,maximum,&)
    @height = -~1.0
    best = -1
    a = (@x+~0.5).floor
    b = (@x+~0.5+@dx*maximum).floor
    c = (@z+~0.5).floor
    d = (@z+~0.5+@dz*maximum).floor
    left = [0,[a,b].min].max
    right = [grid.width-1,[a,b].max].min
    bottom = [grid.depth-1,[c,d].max].min
    row = [0,[c,d].min].max
    while row <= bottom
      col = left
      while col <= right
        i = grid.index(col,row)
        top = yield i
        h = column(col,row,top)
        if h > @height
          @height = h
          best = i
        col += 1
      row += 1
    best
