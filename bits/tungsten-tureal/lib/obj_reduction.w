use mesh_reduction
in Tureal

# Build connected fans of face corners. A single OBJ position can belong
# to both sides of a sail or to separate parts with different UVs. Pair
# only opposite half edges with matching attributes and a gentle bend.
+ ObjPatch
  ro :faces

  -> normal(a,b,c)
    x = (b[1]-a[1])*(c[2]-a[2])-(b[2]-a[2])*(c[1]-a[1])
    y = (b[2]-a[2])*(c[0]-a[0])-(b[0]-a[0])*(c[2]-a[2])
    z = (b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0])
    length = Math.sqrt(x*x+y*y+z*z)
    return [~0.0,~0.0,~0.0] if length < ~1.0e-20
    [x / length,y / length,z / length]

  -> root(i)
    while @parents[i] != i
      @parents[i] = @parents[@parents[i]]
      i = @parents[i]
    i

  -> next_corner(i)
    i%3 == 2 ? i-2 : i+1

  -> compatible(a,b)
    an = @normals[a / 3]
    bn = @normals[b / 3]
    return false if an[0]*bn[0]+an[1]*bn[1]+an[2]*bn[2] < ~0.75
    p = @corners[a]
    q = @corners[next_corner(b)]
    u = @corners[next_corner(a)]
    v = @corners[b]
    return false if p[1] != q[1] || u[1] != v[1]
    (@flat[a / 3] && @flat[b / 3]) || (p[2] == q[2] && u[2] == v[2])

  -> connect
    width = @positions.size
    edges = {}
    @corners.each_with_index ->(corner,i)
      @parents.push(i)
      k = corner[0]*width+@corners[next_corner(i)][0]
      edges[k] = [] if edges[k] == nil
      edges[k].push(i)
    edges.each ->(k,list)
      a = k / width
      b = k%width
      reverse = edges[b*width+a]
      if a < b && reverse != nil && list.size <= 2 && reverse.size <= 2
        list.each ->(i)
          matches = reverse.select ->(j) compatible(i,j)
          if matches.size == 1
            j = matches[0]
            other = list.select ->(m) compatible(m,j)
            if other.size == 1
              @parents[root(i)] = root(next_corner(j))
              @parents[root(next_corner(i))] = root(j)

  -> new(@positions,texcoords,@corners,percent)
    @parents = []
    @normals = []
    @flat = []
    count = @corners.size / 3
    count.times ->(i)
      a,b,c = @corners[3*i],@corners[3*i+1],@corners[3*i+2]
      @normals.push(normal(@positions[a[0]],@positions[b[0]],@positions[c[0]]))
      @flat.push(a[2] != nil && a[2] == b[2] && a[2] == c[2])
    connect()
    ids = {}
    data = []
    vertices = []
    triangles = []
    count.times ->(i)
      face = []
      3.times ->(j)
        id = root(3*i+j)
        if ids[id] == nil
          corner = @corners[id]
          p = @positions[corner[0]]
          uv = corner[1] == nil ? [~0.0,~0.0] : texcoords[corner[1]]
          ids[id] = data.size
          data.push(corner)
          vertices.push([p[0],p[1],p[2],~0.0,~0.0,~0.0,uv[0],uv[1],p[3]])
        index = ids[id]
        face.push(index)
        v = vertices[index]
        3.times ->(k) v[k+3] += @normals[i][k]
      triangles.push(face)
    vertices.each ->(v)
      length = Math.sqrt(v[3]*v[3]+v[4]*v[4]+v[5]*v[5])
      if length > ~1.0e-15
        3.times ->(k) v[k+3] = v[k+3] / length
    result = MeshReduction.new(vertices,triangles,percent)
    @faces = []
    result.faces.each_with_index ->(face,i)
      original = result.ids[i]
      row = []
      if @flat[original] && face != triangles[original]
        n = normal(vertices[face[0]],vertices[face[1]],vertices[face[2]])
        generated = "vn "+n.join(" ")
        face.each ->(id) row.push([data[id][0],data[id][1],generated])
      else
        3.times ->(j)
          p = data[face[j]]
          index = @flat[original] ? @corners[3*original+j][2] : p[2]
          row.push([p[0],p[1],index])
      @faces.push(row)

+ ObjReduction
  ro :before, :after

  -> new(source,@percent)
    @before = 0
    @after = 0
    @positions = []
    @texcoords = []
    @records = [[],[],[]]
    @output = [[],[],[]]
    @indices = [{},{},{}]
    @commands = []
    @corners = []
    File.read(source).split("\n").each ->(line)
      text = line.strip
      pos = text.index("#")
      text = text.slice(0,pos).strip if pos != nil
      if text != ""
        words = text.replace("\t"," ").split(" ").select ->(w) w != ""
        case words[0]
        when "v"
          raise "Invalid OBJ position" if words.size < 4
          color = words.size > 4 ? words.drop(4).join(" ") : ""
          @positions.push([words[1].to_f,words[2].to_f,words[3].to_f,color])
          @records[0].push(text)
        when "vt"
          raise "Invalid OBJ texture coordinate" if words.size < 2
          @texcoords.push([words[1].to_f,words.size > 2 ? words[2].to_f : ~0.0])
          @records[1].push(text)
        when "vn"
          raise "Invalid OBJ normal" if words.size < 4
          @records[2].push(text)
        when "f"
          raise "Invalid OBJ polygon" if words.size < 4
          poly = words.drop(1).map ->(word) corner(word)
          (poly.size-2).times ->(i)
            @corners.push(poly[0])
            @corners.push(poly[i+1])
            @corners.push(poly[i+2])
        when "g","o","s","usemtl","mtllib"
          emit_patch()
          @commands.push(text)
        else
          raise "Unsupported OBJ statement [words[0]]"
    emit_patch()
    raise "No triangles to reduce" if @before == 0

  -> corner(word)
    fields = word.split("/")
    raise "Invalid OBJ corner" if fields.size == 0 || fields.size > 3 || fields[0] == ""
    ids = [nil,nil,nil]
    fields.each_with_index ->(s,j)
      if s != ""
        n = s.to_i
        count = @records[j].size
        raise "Invalid OBJ index" if n == 0 || n > count || n < -count || s != n.to_s
        ids[j] = n < 0 ? count+n : n-1
    ids

  -> map_index(channel,id)
    return "" if id == nil
    index = @indices[channel]
    if index[id] == nil
      @output[channel].push(type(id) == "String" ? id : @records[channel][id])
      index[id] = @output[channel].size.to_s
    index[id]

  -> emit_patch
    return if @corners.size == 0
    patch = ObjPatch.new(@positions,@texcoords,@corners,@percent)
    @before += @corners.size / 3
    @after += patch.faces.size
    @corners = []
    patch.faces.each ->(f)
      words = ["f"]
      f.each ->(p)
        field = map_index(0,p[0])
        field += "/"+map_index(1,p[1]) if p[1] != nil || p[2] != nil
        field += "/"+map_index(2,p[2]) if p[2] != nil
        words.push(field)
      @commands.push(words.join(" "))

  -> write(path)
    File.write(path,(@output[0]+@output[1]+@output[2]+@commands).join("\n")+"\n")
