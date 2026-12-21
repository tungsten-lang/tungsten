in Tureal

# A north-up view with equal scale on both axes. Cell centers are integers,
# including the first cell at (0,0). Keep the subpixel transform reversible.
+ PlanView
  ro :left, :top, :scale, :width, :height, :dragging

  -> new(@grid,side)
    @scale = side.to_f / [@grid.width,@grid.depth].max
    @width = @scale*@grid.width
    @height = @scale*@grid.depth
    @dragging = false
    center(0,0)

  -> center(x,y)
    @left = (x-@width*~0.5).round
    @top = (y-@height*~0.5).round

  -> sx(x)
    @left+(x+~0.5)*@scale

  -> sy(z)
    @top+(z+~0.5)*@scale

  -> cell(mx,my)
    @grid.index(((mx-@left) / @scale).floor,((my-@top) / @scale).floor)

  # Only start a drag inside the chart. Preserve capture outside it and
  # clamp the target until release, so we don't leak a brush stroke.
  -> pointer(mx,my,pressed,held)
    @dragging = false if !held
    @dragging = cell(mx,my) >= 0 if pressed
    return -1 if !@dragging
    x = ((mx-@left) / @scale).floor
    z = ((my-@top) / @scale).floor
    @grid.index([[x,0].max,@grid.width-1].min,[[z,0].max,@grid.depth-1].min)

  # Clip a segment parametrically to the inset. A camera can be far off
  # the chart or completely contain it. Clamping its corners would draw
  # spurious edges in either case.
  -> clip(x,y,a,b)
    lo = ~0.0
    hi = ~1.0
    dx = a-x
    dy = b-y
    if dx.abs < ~0.000001
      return nil if x < @left || x > @left+@width
    else
      u = (@left-x) / dx.to_f
      v = (@left+@width-x) / dx.to_f
      lo = [lo,[u,v].min].max
      hi = [hi,[u,v].max].min
    if dy.abs < ~0.000001
      return nil if y < @top || y > @top+@height
    else
      u = (@top-y) / dy.to_f
      v = (@top+@height-y) / dy.to_f
      lo = [lo,[u,v].min].max
      hi = [hi,[u,v].max].min
    return nil if hi <= lo
    [x+lo*dx,y+lo*dy,x+hi*dx,y+hi*dy]

  -> footprint(camera)
    lines = []
    a = camera.sightline(0,0)
    w = camera.width
    h = camera.height
    [[w,0],[w,h],[0,h],[0,0]].each ->(corner)
      b = camera.sightline(corner[0],corner[1])
      edge = clip(sx(a.x),sy(a.z),sx(b.x),sy(b.z))
      lines.push(edge) if edge != nil
      a = b
    lines
