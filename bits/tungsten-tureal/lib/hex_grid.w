use grid
use camera
in Tureal

# Pointy-top, unit-radius hexagonal prisms. The axial disk has dense
# cell IDs so Routes and TimedRoutes can use it without padding cells.
+ HexGrid
  ro :radius, :count, :xs, :zs, :corners

  -> new(@radius)
    raise "Invalid hex radius" if type(@radius) != "Int" || @radius < 0 || @radius > 64
    @stride = @radius*2+1
    @ids = Array.new(@stride*@stride,-1)
    @qs = []
    @rs = []
    @xs = []
    @zs = []
    @corners = []
    @apothem = ~0.8660254037844386
    @axes = [[~1.0,~0.0],[~0.5,@apothem],[~0.5,-@apothem]]
    6.times ->(k)
      a = k*~1.0471975511965976
      @corners.push([Math.sin(a),Math.cos(a)])
    @stride.times ->(row)
      r = row-@radius
      @stride.times ->(col)
        q = col-@radius
        if (q+r).abs <= @radius
          @ids[row*@stride+col] = @xs.size
          @qs.push(q)
          @rs.push(r)
          @xs.push(~1.7320508075688772*(q+r*~0.5))
          @zs.push(~1.5*r)
    @count = @xs.size
    @edges = []
    @count.times ->(i)
      adjacent = []
      [[1,0],[1,-1],[0,-1],[-1,0],[-1,1],[0,1]].each ->(d)
        j = index(@qs[i]+d[0],@rs[i]+d[1])
        adjacent.push(j) if j >= 0
      @edges.push(adjacent)

  -> index(q,r)
    return -1 if q.abs > @radius || r.abs > @radius
    @ids[(r+@radius)*@stride+q+@radius]

  -> neighbors(i)
    @edges[i]

  -> distance(a,b)
    q = @qs[a]-@qs[b]
    r = @rs[a]-@rs[b]
    [q.abs,r.abs,(q+r).abs].max

  -> around(i,reach)
    result = []
    width = reach*2+1
    width.times ->(row)
      width.times ->(col)
        q = col-reach
        r = row-reach
        j = index(@qs[i]+q,@rs[i]+r)
        result.push(j) if j >= 0 && (q+r).abs <= reach
    result

  # Clip the sightline against three pairs of vertical faces. Returning
  # entry height also lets the exposed side of a cliff win a pick.
  -> prism(ray,i,high)
    x = ray.x-@xs[i]
    z = ray.z-@zs[i]
    low = ~0.0
    @axes.each ->(axis)
      p = x*axis[0]+z*axis[1]
      v = ray.dx*axis[0]+ray.dz*axis[1]
      if v.abs < ~0.00000001
        high = -~1.0 if p.abs > @apothem
      else
        center = -p / v
        half = @apothem / v.abs
        low = center-half if center-half > low
        high = center+half if center+half < high
    high < low ? -~1.0 : high

  # Project the sightline at ground and maximum elevation into axial
  # coordinates. A corner extends 2/3 of a cell along either axis.
  # Pass a cached upper bound for large maps to avoid scanning heights.
  -> pick(camera,mx,my,heights,ceiling = nil)
    ray = camera.sightline(mx,my)
    ceiling = heights.max if ceiling == nil
    r0 = ray.z / ~1.5
    r1 = (ray.z+ray.dz*ceiling) / ~1.5
    q0 = ray.x / (~2.0*@apothem)-r0*~0.5
    q1 = (ray.x+ray.dx*ceiling) / (~2.0*@apothem)-r1*~0.5
    margin = ~0.666666667
    r = [-@radius,([r0,r1].min-margin).ceil].max
    end_r = [@radius,([r0,r1].max+margin).floor].min
    start_q = [-@radius,([q0,q1].min-margin).ceil].max
    end_q = [@radius,([q0,q1].max+margin).floor].min
    best = -~1.0
    hit = -1
    while r <= end_r
      q = start_q
      while q <= end_q
        i = index(q,r)
        if i >= 0 && heights[i] > best
          high = prism(ray,i,heights[i])
          if high > best
            best = high
            hit = i
        q += 1
      r += 1
    hit
