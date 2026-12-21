use light
in Tureal

# A snapshot of stationary lights, shared by every view. The grid stores
# conservative XZ bounds. The fragment shader rejects by 3D distance and
# cone, so a narrow spotlight is never lost at a cell boundary.
+ LightGrid
  ro :count, :side, :step, :x, :z, :peak, :references, :data
  ro :volumes, :spreads

  # Diagnostic channel for the nearest active fixed source in plan view.
  # An empty grid leaves the normal camera view selected.
  -> lamp_channel(x,z)
    channel = 0
    best = nil
    @volumes.each_with_index ->(p,i)
      dx = x-p[0]
      dz = z-p[2]
      distance = dx*dx+dz*dz
      if best == nil || distance < best
        best = distance
        channel = 16+i
    channel

  -> .limit
    256

  -> new(lamps)
    @count = lamps.size
    raise "Too many stationary lights" if @count > LightGrid.limit
    @spreads = f32[@count]
    lamps.each_with_index ->(lamp,i) @spreads[i] = lamp.spread
    @volumes = lamps.map ->(p) p.volume
    @step = 2
    @x = 0
    @z = 0
    @side = 0
    @peak = 0
    @references = 0
    @data = nil
    return if @count == 0
    lamps.each ->(p)
      [p.x,p.y,p.z,p.range].each ->(v)
        raise "Light outside grid precision" if !(v.abs <= 1048576)
    @x = lamps.map(->(p) (p.x.to_f-p.range).floor).min-1
    @z = lamps.map(->(p) (p.z.to_f-p.range).floor).min-1
    extent = lamps.map(->(p) [p.x-@x,p.z-@z].max+p.range).max
    @step *= 2 while extent >= @step*64
    @side = (extent / @step.to_f).floor+1
    tiles = @side*@side
    bins = []
    tiles.times -> bins.push([])
    lamps.each_with_index ->(p,j)
      min_x = column(p.x-p.range)
      max_x = column(p.x+p.range)
      min_z = row(p.z-p.range)
      max_z = row(p.z+p.range)
      (min_z..max_z).each ->(v)
        (min_x..max_x).each ->(u)
          list = bins[u+v*@side]
          list.push(tiles+3*j)
          @peak = list.size if list.size > @peak
          @references += 1
    # RGBA32F, 256 texels per row. Each cell holds (first scalar index,
    # count). Each index points at three consecutive light texels.
    start = (tiles+3*@count)*4
    rows = (start+@references+1023) / 1024
    @data = f32[rows*1024]
    bins.each_with_index ->(list,i)
      @data[i*4] = start.to_f
      @data[i*4+1] = list.size.to_f
      list.each ->(offset)
        @data[start] = offset.to_f
        start += 1
    lamps.each_with_index ->(p,i)
      at = (tiles+3*i)*4
      d = p.direction
      c = p.color
      [p.x,p.y,p.z,p.range,d[0],d[1],d[2],p.outer,c[0],c[1],c[2],p.inner].each_with_index ->(v,k)
        @data[at+k] = v.to_f

  -> column(px)
    ((px-@x) / @step.to_f).floor

  -> row(pz)
    ((pz-@z) / @step.to_f).floor

  # Decode the same offsets as texelFetch for diagnostics and CPU checks.
  -> candidates(px,pz)
    u = column(px)
    v = row(pz)
    return [] if u < 0 || v < 0 || u >= @side || v >= @side
    cell = (u+@side*v)*4
    first = @data[cell].to_i
    ids = []
    @data[cell+1].to_i.times ->(i)
      ids.push((@data[first+i].to_i-@side*@side) / 3)
    ids

  -> upload(handle)
    raise "Light grid upload failed" if !ccall("w_tu_light_grid",handle,@data,@x,@z,~1.0 / @step,@side,@spreads)
