use page_priority
in Tureal

# Child IDs in a TVG directory are 4 * parent + 1 through + 4. Only
# internal pages have a projected error to test. Use request offsets in
# the heap so origins, spans and levels need space for just one cut.
-> tu_terrain_select(bounds,order,status,rect,levels,ids,scores,view,previous,limit,span,threshold) (f64[] i64[] u8[] f64[] i64[] i64[] f64[] f64[] i64 i64 f64 f64) i64
  i = 0 ## i64
  while i < previous
    status[order[i]] = 0
    i += 1
  order[0] = 0
  rect[0] = -span*~0.5
  rect[1] = rect[0]
  rect[2] = span
  levels[0] = 0
  count = 1 ## i64
  n = 0 ## i64
  i = 0
  while i < count
    id = order[i]
    status[id] = 1
    if count+4 <= limit && 3*id < bounds.size
      x = rect[3*i]
      z = rect[3*i+1]
      side = rect[3*i+2]
      dx = x+side*~0.5-view[0]
      dy = bounds[3*id]-view[1]
      dz = z+side*~0.5-view[2]
      radius = bounds[3*id+1]
      forward = dx*view[3]+dy*view[4]+dz*view[5]
      across = dx*view[6]+dz*view[7]
      up = dy*view[8]-view[4]*(dx*view[7]-dz*view[6])
      if forward+radius > 0 && across.abs <= forward*view[9]+radius*view[11] && up.abs <= forward*view[10]+radius*view[12]
        distance = Math.sqrt(dx*dx+dy*dy+dz*dz)-radius*~0.55
        distance = side*~0.4 if distance < side*~0.4
        score = bounds[3*id+2]*view[13] / distance
        n = tu_cluster_push(ids,scores,n,i,score) if score > threshold
    i += 1
    if i == count && n > 0 && count+4 <= limit
      parent = tu_cluster_pop(ids,scores,n)
      n -= 1
      page = order[parent]
      status[page] = 2
      half = rect[3*parent+2]*~0.5
      j = 0 ## i64
      while j < 4
        order[count] = 4*page+1+j
        levels[count] = levels[parent]+1
        rect[3*count] = rect[3*parent]+(j%2)*half
        rect[3*count+1] = rect[3*parent+1]+(j / 2)*half
        rect[3*count+2] = half
        count += 1
        j += 1
  count

+ TerrainSelection
  ro :order, :status, :count

  -> new(directory,pages,capacity,@span,height)
    @view = f64[14]
    @count = 0
    @order = i64[capacity]
    @status = u8[pages]
    @rect = f64[3*capacity]
    @levels = i64[capacity]
    @ids = i64[capacity]
    @scores = f64[capacity]
    internal = (pages-1) / 4
    @bounds = f64[3*internal]
    next_level = 1
    side = @span
    internal.times ->(id)
      if id == next_level
        next_level = 4*next_level+1
        side *= ~0.5
      j = id*6
      low = (directory.byte_at(j)+256*directory.byte_at(j+1))*height / ~65535.0
      high = (directory.byte_at(j+2)+256*directory.byte_at(j+3))*height / ~65535.0
      @bounds[3*id] = (low+high)*~0.5
      @bounds[3*id+1] = Math.sqrt(side*side*~0.5+(high-low)*(high-low)*~0.25)
      @bounds[3*id+2] = (directory.byte_at(j+4)+256*directory.byte_at(j+5))*height / ~65535.0

  -> select(eye,width,height,threshold,limit)
    raise "Invalid cut budget" if limit < 1 || limit > @order.size
    ax = eye.tx-eye.x
    ay = eye.ty-eye.y
    az = eye.tz-eye.z
    horizontal = Math.hypot(ax,az)
    length = Math.hypot(horizontal,ay)
    t = Math.tan(eye.fov*~0.00872664625997)
    w = t*width / height
    @view[0] = eye.x
    @view[1] = eye.y
    @view[2] = eye.z
    @view[3] = ax / length
    @view[4] = ay / length
    @view[5] = az / length
    @view[6] = -az / horizontal
    @view[7] = ax / horizontal
    @view[8] = horizontal / length
    @view[9] = w
    @view[10] = t
    @view[11] = Math.sqrt(1+w*w)
    @view[12] = Math.sqrt(1+t*t)
    @view[13] = height / (2*t)
    @count = tu_terrain_select(@bounds,@order,@status,@rect,@levels,@ids,@scores,@view,@count,limit,@span,threshold)

  # Materialize only the pages the upload budget actually admits.
  -> request(i)
    [@order[i],@rect[3*i],@rect[3*i+1],@rect[3*i+2],@levels[i]]
