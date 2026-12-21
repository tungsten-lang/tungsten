use edge_reducer
in Tureal

# TMG1 stores a binary tree of indexed meshes, in child-before-parent
# order. A cluster owns all its vertices so it needs no other pages to draw.
# Input vertices contain position, normal, UV and an RRGGBBAA color.
+ ClusterCook < Tureal:EdgeReducer
  ro :count, :triangles, :root_triangles

  -> new(@vertices,@faces,@leaf = 512)
    raise "Invalid leaf size" if @leaf < 8 || @leaf > 8192
    @triangles = @faces.size
    raise "Empty mesh" if @triangles == 0 || @vertices.size < 3
    @vertices.each ->(v)
      raise "Expected XYZ, normal, UV and color" if v.size != 9
      8.times ->(j) raise "Invalid mesh component" if !(v[j].abs < ~1.0e12)
      raise "Invalid color" if type(v[8]) != "Int" || v[8] < 0 || v[8] > 0xffffffff
    @faces.each ->(f)
      raise "Expected triangles" if f.size != 3
      f.each ->(i) raise "Invalid vertex index" if type(i) != "Int" || i < 0 || i >= @vertices.size
    @count = nodes(@triangles)

  -> nodes(n)
    return 1 if n <= @leaf
    1+nodes(n / 2)+nodes(n-n / 2)

  -> word(buf,at,n)
    4.times ->(j) buf[at+j] = (n >> (8*j)) & 255

  -> real(buf,at,x)
    bits = raw_f32_to_bits(x ## f32) ## u64
    word(buf,at,bits)

  -> reduce(faces)
    n = @vertices.size
    out = faces
    error = ~0.0
    6.times ->
      return [out,error] if out.size <= @leaf
      rings = {}
      edges = {}
      out.each ->(f)
        3.times ->(i)
          a = f[i]
          b = f[(i+1)%3]
          rings[a] = [] if rings[a] == nil
          rings[a].push(f)
          k = a < b ? a*n+b : b*n+a
          edges[k] = (edges[k] || 0)+1
      fixed = {}
      edges.each ->(k,v)
        if v != 2
          fixed[k / n] = true
          fixed[k%n] = true
      candidates = []
      edges.each ->(k,v)
        a = k / n
        b = k%n
        if v == 2 && !(fixed[a] && fixed[b])
          p = @vertices[a]
          q = @vertices[b]
          dot = p[3]*q[3]+p[4]*q[4]+p[5]*q[5]
          if dot > ~0.70 && p[8] == q[8]
            cost = distance(a,b)*(1+12*(1-[dot,~1.0].min))
            candidates.push([cost,a,b])
      order = candidates.sort_by ->(c) c[0]
      used = {}
      remap = {}
      worst = ~0.0
      i = 0
      while i < order.size && out.size-2*remap.size > @leaf
        a = order[i][1]
        b = order[i][2]
        i += 1
        if !used[a] && !used[b]
          if fixed[a] || (!fixed[b] && rings[a].size > rings[b].size)
            a,b = b,a
          if legal(a,b,rings)
            remap[a] = b
            worst = [worst,distance(a,b)].max
            # Independent collapses cannot modify the same triangle.
            rings[a].each ->(f)
              f.each ->(k) used[k] = true
      return [out,error] if remap.size == 0
      reduced = []
      out.each ->(f)
        a = remap[f[0]] || f[0]
        b = remap[f[1]] || f[1]
        c = remap[f[2]] || f[2]
        reduced.push([a,b,c]) if a != b && b != c && c != a
      out = reduced
      error += Math.sqrt(worst)
    [out,error]

  -> emit(file,faces,box,l,r,error)
    ids = {}
    verts = []
    indices = u8[6*faces.size]
    off = 0
    faces.each ->(f)
      f.each ->(i)
        if ids[i] == nil
          ids[i] = verts.size
          verts.push(i)
        k = ids[i]
        indices[off] = k & 255
        indices[off+1] = k >> 8
        off += 2
    raise "Cluster too dense, split the source primitive" if verts.size > 65535 || faces.size > 65535
    bytes = u8[36*verts.size]
    verts.each_with_index ->(id,j)
      v = @vertices[id]
      8.times ->(i) real(bytes,36*j+i*4,v[i])
      4.times ->(i) bytes[36*j+32+i] = (v[8] >> (24-8*i)) & 255
    pos = @next*44
    [l,r,verts.size,faces.size].each_with_index ->(v,i) word(@directory,pos+4*i,v)
    6.times ->(i) real(@directory,pos+16+4*i,box[i])
    real(@directory,pos+40,error)
    raise "Short mesh write" if file.write(bytes) != bytes.size || file.write(indices) != indices.size
    @next += 1
    [@next,faces,error]

  -> build(file,faces)
    box = [~1.0e12,~1.0e12,~1.0e12,-~1.0e12,-~1.0e12,-~1.0e12]
    faces.each ->(f)
      f.each ->(i)
        p = @vertices[i]
        3.times ->(j)
          box[j] = p[j] if p[j] < box[j]
          box[j+3] = p[j] if p[j] > box[j+3]
    return emit(file,faces,box,0,0,~0.0) if faces.size <= @leaf
    axis = 0
    3.times ->(j) axis = j if box[j+3]-box[j] > box[axis+3]-box[axis]
    ordered = faces.sort_by ->(f)
      @vertices[f[0]][axis]+@vertices[f[1]][axis]+@vertices[f[2]][axis]
    mid = ordered.size / 2
    left = build(file,ordered.slice(0,mid))
    right = build(file,ordered.slice(mid,ordered.size-mid))
    result = reduce(left[1]+right[1])
    emit(file,result[0],box,left[0],right[0],result[1]+[left[2],right[2]].max)

  -> write(path)
    @next = 0
    @directory = u8[44*@count]
    header = u8[8]
    word(header,0,@count)
    word(header,4,@triangles)
    File.open(path,"wb") ->(file)
      file.write("TMG1")
      file.write(header)
      file.seek(12+@directory.size)
      root = build(file,@faces)
      raise "Incomplete mesh tree" if @next != @count
      @root_triangles = root[1].size
      file.seek(12)
      raise "Short mesh directory" if file.write(@directory) != @directory.size
