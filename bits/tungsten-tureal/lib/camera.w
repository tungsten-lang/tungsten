use sightline
in Tureal

# Right-handed, Y up. Screen projection and picking use exactly the same
# orthographic basis as the GPU, including after rotation and zoom.
+ Orbit
  ro :x, :z, :span, :yaw, :pitch
  rw :width, :height

  -> new(@width, @height)
    reset(~0.0, ~0.0, ~14.0)

  -> reset(x, z, span)
    @x = x.to_f
    @z = z.to_f
    @span = span.to_f
    @yaw = ~0.0
    @pitch = ~0.61547970867
    turn(~0.7853981634)

  -> turn(delta)
    @yaw = @yaw + delta
    @co = Math.cos(@yaw)
    @si = Math.sin(@yaw)
    @up = Math.sin(@pitch)
    @forward = Math.cos(@pitch)

  -> tilt(angle)
    # Keep the ground-plane intersection and the camera's up vector defined.
    @pitch = angle
    @pitch = ~0.0001 if @pitch < ~0.0001
    @pitch = ~1.5706 if @pitch > ~1.5706
    turn(~0.0)

  -> zoom(factor,minimum = ~4.0)
    @span = @span * factor
    @span = minimum if @span < minimum
    @span = ~360.0 if @span > 360

  # Offset the ground target so a point above the ground projects to
  # screen center. A fractional step provides camera damping.
  -> focus(x,y,z,amount = ~1.0)
    offset = y*@forward / @up
    @x += amount*(x-offset*@si-@x)
    @z += amount*(z-offset*@co-@z)

  -> pan(right, down)
    @x += (right * @co + down * @si / @up) * @span / @height
    @z += (down * @co / @up - right * @si) * @span / @height

  -> project_x(x, z)
    @width * ~0.5 + ((x - @x) * @co - (z - @z) * @si) * @height / @span

  -> project_y(x, y, z)
    @height * ~0.5 + (((x - @x) * @si + (z - @z) * @co) * @up - y * @forward) * @height / @span

  -> sightline(mx,my)
    right = (mx - @width * ~0.5) * @span / @height
    down = (my - @height * ~0.5) * @span / @height
    x = @x + @co * right + @si * down / @up
    z = @z - @si * right + @co * down / @up
    Sightline.new(x,z,@si * @forward / @up,@co * @forward / @up)

  -> plane_cell(grid, mx, my, y)
    ray = sightline(mx,my)
    x = (ray.x + ray.dx*y + ~0.5).floor
    z = (ray.z + ray.dz*y + ~0.5).floor
    grid.index(x, z)

  # Conservative half-open grid rectangle for markers from ground to
  # max_height. Project both ends of the elevation interval back to XZ.
  -> cell_bounds(grid,max_height,padding)
    scale = @span / @height
    right = (@width*~0.5+padding)*scale
    down = (@height*~0.5+padding)*scale / @up
    half = max_height*@forward / (@up*2)
    cx = @x+@si*half
    cz = @z+@co*half
    dx = @co.abs*right+@si.abs*(down+half)
    dz = @si.abs*right+@co.abs*(down+half)
    [[(cx-dx).floor,0].max,[(cz-dz).floor,0].max,[(cx+dx).floor+1,grid.width].min,[(cz+dz).floor+1,grid.depth].min]

  # Enclose all visible receivers in an XZ slab of bounded height. A caster
  # can lie outside the camera, but its shadow shares the receiver's light
  # coordinates. A one-unit margin covers snapping and the filter footprint.
  -> shadow_span(max_height)
    diagonal = Math.hypot(@span * @width / @height, @span / @up)
    diagonal + 2 * max_height / @up + 2

  -> apply
    apply_plane(false,~0.0)

  -> reflected(level)
    ReflectedOrbit.new(self,level)

  -> apply_plane(mirror,level)
    # At large spans the near plane can otherwise bisect the foreground.
    distance = [~60.0,~10.0+@span*~0.5*@forward / @up].max
    distance = ~460.0 if distance > 460
    target = mirror ? level*2 : ~0.0
    eye = mirror ? target-@up*distance : @up*distance
    ccall("w_tu_camera", @x + @si * @forward * distance, eye, @z + @co * @forward * distance, @x, target, @z, @span, false)

# Keep the gameplay projection and picking basis immutable across passes.
+ ReflectedOrbit
  -> new(@orbit,@level)

  -> apply
    @orbit.apply_plane(true,@level)
