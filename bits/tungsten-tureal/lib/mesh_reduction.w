use edge_reducer
in Tureal

# Endpoint quadric error minimization keeps authored attributes on their
# original vertices. At every pass a set of independent contractions is
# chosen. Plane quadrics accumulate over the entire history of a vertex.
+ MeshReduction < Tureal:EdgeReducer
  ro :faces, :ids

  -> new(@vertices,faces,percent)
    raise "Expected 1 to 99 percent" if type(percent) != "Int" || percent < 1 || percent > 99
    raise "Expected triangle geometry" if faces.size == 0 || @vertices.size < 3
    @protect_uv = true
    @n = @vertices.size
    @faces = faces
    @goal = [1,(faces.size*percent+99) / 100].max
    @quadrics = []
    @ids = []
    low = @vertices.first.slice(0,3)
    high = low.dup
    @vertices.each ->(v)
      raise "Expected position, normal, UV and color" if v.size != 9
      8.times ->(j) raise "Invalid vertex component" if !(v[j].abs < ~1.0e12)
      3.times ->(axis)
        low[axis] = v[axis] if v[axis] < low[axis]
        high[axis] = v[axis] if v[axis] > high[axis]
      @quadrics.push(Array.new(11,~0.0))
    # A percentage alone can destroy the only reducible surface when
    # small disconnected parts consume the target. Bound area-weighted
    # RMS distance to the original planes at 0.5% of the largest extent.
    span = [high[0]-low[0],high[1]-low[1],high[2]-low[2]].max
    @tolerance2 = span*span*~0.000025
    @fixed = Array.new(@n,false)
    faces.each_with_index ->(f,i)
      raise "Expected triangles" if f.size != 3
      f.each ->(id) raise "Invalid vertex index" if type(id) != "Int" || id < 0 || id >= @n
      plane(f)
      @ids.push(i)
    while @faces.size >= @goal+2
      break if !contract()

  -> plane(f)
    a = @vertices[f[0]]
    b = @vertices[f[1]]
    c = @vertices[f[2]]
    x = (b[1]-a[1])*(c[2]-a[2])-(b[2]-a[2])*(c[1]-a[1])
    y = (b[2]-a[2])*(c[0]-a[0])-(b[0]-a[0])*(c[2]-a[2])
    z = (b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0])
    area = Math.sqrt(x*x+y*y+z*z)
    if area <= ~1.0e-24
      f.each ->(i) @fixed[i] = true
      return
    d = -(x*a[0]+y*a[1]+z*a[2])
    outer = [x*x,x*y,x*z,x*d,y*y,y*z,y*d,z*z,z*d,d*d]
    # Divide the unnormalized outer product by the doubled area. Large
    # triangles therefore weigh more than slivers in the error metric.
    qa = @quadrics[f[0]]
    qb = @quadrics[f[1]]
    qc = @quadrics[f[2]]
    qa[10] += area
    qb[10] += area
    qc[10] += area
    k = 0
    while k < 10
      w = outer[k] / area
      qa[k] += w
      qb[k] += w
      qc[k] += w
      k += 1

  -> cost(from,to)
    q = @quadrics[from]
    p = @vertices[to]
    x = p[0]
    y = p[1]
    z = p[2]
    q[0]*x*x+q[4]*y*y+q[7]*z*z+q[9]+2*(x*(y*q[1]+z*q[2]+q[3])+y*(z*q[5]+q[6])+z*q[8])

  -> candidates
    @rings = Array.new(@n,nil)
    edges = {}
    @faces.each ->(f)
      i = 0
      while i < 3
        a = f[i]
        b = f[(i+1)%3]
        @rings[a] = [] if @rings[a] == nil
        @rings[a].push(f)
        i += 1
        k = a < b ? a*@n+b : b*@n+a
        edges[k] = (edges[k] || 0)+1
    edges.each ->(k,v)
      if v != 2
        @fixed[k / @n] = true
        @fixed[k%@n] = true
    choices = []
    edges.each ->(k,v)
      a = k / @n
      b = k%@n
      if v == 2 && !(@fixed[a] && @fixed[b]) && a != b
        p = @vertices[a]
        q = @vertices[b]
        dot = p[3]*q[3]+p[4]*q[4]+p[5]*q[5]
        if (dot > ~0.70 || (dot == 0 && p[3] == 0 && p[4] == 0 && p[5] == 0)) && p[8] == q[8]
          forward = cost(a,b)
          reverse = cost(b,a)
          if @fixed[a] || (!@fixed[b] && reverse < forward)
            a,b = b,a
            forward = reverse
          # A length penalty breaks coplanar ties and avoids long skinny
          # triangles. The fourth power has the same units as the quadric.
          length2 = distance(a,b)
          score = (forward > 0 ? forward : ~0.0)+~0.001*length2*length2
          choices.push([score,a,b]) if forward <= @quadrics[a][10]*@tolerance2
    choices.sort_by ->(row) row[0]

  -> contract
    order = candidates()
    used = Array.new(@n,false)
    remap = Array.new(@n,nil)
    changes = 0
    limit = (@faces.size-@goal) / 2
    i = 0
    while i < order.size && changes < limit
      a = order[i][1]
      b = order[i][2]
      i += 1
      if !used[a] && !used[b]
        if legal(a,b,@rings)
          remap[a] = b
          changes += 1
          qa = @quadrics[a]
          qb = @quadrics[b]
          j = 0
          while j < 11
            qb[j] += qa[j]
            j += 1
          @rings[a].each ->(f)
            used[f[0]] = true
            used[f[1]] = true
            used[f[2]] = true
    return false if changes == 0
    output = []
    ids = []
    @faces.each_with_index ->(f,j)
      a = remap[f[0]] || f[0]
      b = remap[f[1]] || f[1]
      c = remap[f[2]] || f[2]
      if a == f[0] && b == f[1] && c == f[2]
        output.push(f)
        ids.push(@ids[j])
      elsif a != b && b != c && a != c
        output.push([a,b,c])
        ids.push(@ids[j])
    raise "Unexpected topology change" if @faces.size-output.size != 2*changes
    @faces = output
    @ids = ids
    true
