in Tureal

# Bounds are in voxel coordinates relative to probe zero. Keep the inner
# loop in machine arithmetic, without allocating intervals for each plane.
-> tu_project_paths(out,j,x,y,z,u,v,w,dx,dy,dz,reach) (u8[] i64 f64 f64 f64 f64 f64 f64 f64 f64 f64 f64) i64
  entries = 0 ## i64
  layer = 0 ## i64
  while layer < 12
    cy = (layer*2) ## f64
    a = ~0.0
    b = reach
    if dy != 0
      a = ((dy > 0 ? y : v)-cy) / dy
      b = ((dy > 0 ? v : y)-cy) / dy
      a = ~0.0 if a < 0
      b = reach if b > reach
    elsif cy < y || cy > v
      b = -~1.0
    if a <= b
      left = ((x-dx*(dx > 0 ? b : a))*~0.5).ceil
      right = ((u-dx*(dx > 0 ? a : b))*~0.5).floor+1
      bottom = ((z-dz*(dz > 0 ? b : a))*~0.5).ceil
      top = ((w-dz*(dz > 0 ? a : b))*~0.5).floor+1
      left = 0 if left < 0
      bottom = 0 if bottom < 0
      right = 48 if right > 48
      top = 48 if top > 48
      if left < right && bottom < top
        out[j] = left
        out[j+1] = bottom
        out[j+2] = right
        out[j+3] = top
        entries += (right-left)*(top-bottom)
    layer += 1
    j += 4
  entries

# A texel in the first-hit atlas belongs to one probe and direction.
# Project the dirty voxel box backwards along each ray to the twelve
# planes of probe origins. Each projection is bounded by an XZ rectangle.
# Rectangles are disjoint because directions and planes have separate tiles.
+ PathUpdates
  ro :rectangles, :entries, :retained

  -> new(patches,rays,extended,move = nil)
    count = extended ? 64 : 32
    @entries = 0
    @spans = nil
    @rectangles = nil
    @retained = nil
    if move != nil
      retained_paths(move,rays,count,extended ? 24 : 8)
      return
    @rectangles = u8[count*12*4]
    # Use the same half-open rectangles that the surface capture clears,
    # including any gaps between two edits merged on the same layer.
    x = 96
    z = 96
    y = 24
    u = 0
    v = 0
    w = 0
    24.times ->(k)
      r = patches[k]
      if r != nil
        y = k if k < y
        v = k+1
        x = r[0] if r[0] < x
        z = r[1] if r[1] < z
        u = r[2] if r[2] > u
        w = r[3] if r[3] > w
    return if v == 0
    reach = extended ? ~48.0 : ~16.0
    # Probe centers are 1.5 + 2*i. Expand by a hundredth of a voxel
    # before projecting to cover accumulated float error in the GPU DDA.
    count.times ->(i)
      d = rays[i]
      @entries += tu_project_paths(@rectangles,i*48,x-~1.51,y-~1.51,z-~1.51,u-~1.49,v-~1.49,w-~1.49,d[0],d[1],d[2],reach)

  # The near boundary of the incoming strip is the last place a cached
  # path could encounter new geometry. Exclude origins whose rays can
  # reach that strip. Each bound is expressed in two-voxel probe steps.
  -> retained_paths(move,rays,count,reach)
    @retained = u8[count*4]
    count.times ->(i)
      d = rays[i]
      x = move.dx < 0 ? [-move.dx / 2+[-d[0]*reach,~0.0].max.ceil,48].min : 0
      z = move.dz < 0 ? [-move.dz / 2+[-d[2]*reach,~0.0].max.ceil,48].min : 0
      u = move.dx > 0 ? [48-move.dx / 2-[d[0]*reach,~0.0].max.ceil,0].max : 48
      w = move.dz > 0 ? [48-move.dz / 2-[d[2]*reach,~0.0].max.ceil,0].max : 48
      @retained[4*i] = x
      @retained[4*i+1] = z
      @retained[4*i+2] = u
      @retained[4*i+3] = w
      @entries += (48*48-(u-x)*(w-z))*12

  # Top-down view of the last update. A 2D difference array counts
  # writes across all directions and probe planes without reading back
  # the atlas. Build and compress runs only when an inspector is visible.
  -> spans
    return @spans if @spans != nil
    @spans = []
    grid = Array.new(49*49,0)
    boxes = @retained || @rectangles
    weight = 1
    if @retained != nil
      weight = -12
      grid[0] = (@retained.size / 4)*12
    (boxes.size / 4).times ->(k)
      j = k*4
      x = boxes[j]
      u = boxes[j+2]
      if x < u
        z = boxes[j+1]*49
        w = boxes[j+3]*49
        grid[z+x] += weight
        grid[z+u] -= weight
        grid[w+x] -= weight
        grid[w+u] += weight
    48.times ->(z)
      start = 0
      running = 0
      previous = 0
      48.times ->(x)
        j = z*49+x
        running += grid[j]
        grid[j] = running
        grid[j] += grid[j-49] if z > 0
        if previous != grid[j]
          @spans.push([start,z,x-start,previous]) if previous > 0
          previous = grid[j]
          start = x
      @spans.push([start,z,48-start,previous]) if previous > 0
    @spans
