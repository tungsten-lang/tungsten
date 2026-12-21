in Tureal

# Map world cells to persistent physical locations on each 96 × 96
# ring. Moving the window changes which rows and columns are valid.
+ VolumeWindow
  ro :x, :z, :aligned

  -> new(origin,step)
    @x = (origin[0] / step).round
    @z = (origin[2] / step).round
    @aligned = @x*step == origin[0] && @z*step == origin[2]

  -> move(next_window)
    return nil if !@aligned || next_window == nil || !next_window.aligned
    dx = next_window.x-@x
    dz = next_window.z-@z
    return nil if dx%2 != 0 || dz%2 != 0 || dx.abs >= 96 || dz.abs >= 96
    return nil if dx == 0 && dz == 0
    VolumeScroll.new(dx,dz)

# A destination cell (x,z) overlaps (x+dx,z+dz). Two disjoint
# strips cover the L of new terrain even on a diagonal crossing.
+ VolumeScroll
  ro :dx, :dz, :strips

  -> new(@dx,@dz)
    @strips = []
    left = [0,-@dx].max
    right = [96,96-@dx].min
    @strips.push([0,0,left,96]) if @dx < 0
    @strips.push([right,0,96,96]) if @dx > 0
    @strips.push([left,0,right,-@dz]) if @dz < 0
    @strips.push([left,96-@dz,right,96]) if @dz > 0
