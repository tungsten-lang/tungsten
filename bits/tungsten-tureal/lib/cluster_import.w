use gltf
use cluster_cook
in Tureal

# Import one static glTF primitive in its mesh-local coordinates. The
# caller chooses the shader and material when placing the cooked asset.
+ ClusterImport
  -> new(path)
    @source = Gltf.new(path)
    @data = GltfData.new(@source)

  -> channel(x)
    ([[x,~0.0].max,~1.0].min*~255.0).round

  -> load(mesh = 0,primitive = 0,leaf = 512)
    list = @source.lookup("meshes",mesh)["primitives"]
    raise "Invalid primitive" if primitive < 0 || primitive >= list.size
    item = list[primitive]
    attr = item["attributes"]
    raise "Expected static triangles" if (item["mode"] || 4) != 4 || item["targets"] != nil || attr["JOINTS_0"] != nil
    p = @data.accessor(attr["POSITION"],"VEC3",3)
    n = attr["NORMAL"] == nil ? nil : @data.accessor(attr["NORMAL"],"VEC3",3)
    uv = attr["TEXCOORD_0"] == nil ? nil : @data.accessor(attr["TEXCOORD_0"],"VEC2",2)
    colors = nil
    if attr["COLOR_0"] != nil
      shape = @source.lookup("accessors",attr["COLOR_0"])["type"]
      raise "Invalid color shape" if !["VEC3","VEC4"].include?(shape)
      colors = @data.accessor(attr["COLOR_0"],shape,shape == "VEC4" ? 4 : 3)
    [n,uv,colors].each ->(a)
      raise "Mismatched vertex stream" if a != nil && a.size != p.size
    indices = item["indices"] == nil ? nil : @data.indices(item["indices"])
    count = indices == nil ? p.size : indices.size
    raise "Incomplete triangle" if count%3 != 0
    verts = []
    ids = []
    seen = {}
    p.each_with_index ->(v,i)
      color = 0xffffffff
      if colors != nil
        c = colors[i]
        color = (channel(c[0]) << 24)+(channel(c[1]) << 16)+(channel(c[2]) << 8)+(c.size == 4 ? channel(c[3]) : 255)
      row = v+(n == nil ? [~0.0,~0.0,~0.0] : n[i])+(uv == nil ? [~0.0,~0.0] : uv[i])+[color]
      # Weld repeated triangle corners only when every attribute agrees.
      key = row.to_s
      if seen[key] == nil
        seen[key] = verts.size
        verts.push(row)
      ids.push(seen[key])
    faces = []
    (count / 3).times ->(i)
      f = []
      3.times ->(j)
        k = indices == nil ? i*3+j : indices[i*3+j]
        raise "Index outside vertex buffer" if k >= p.size
        f.push(ids[k])
      faces.push(f)
      if n == nil
        a = verts[f[0]]
        b = verts[f[1]]
        c = verts[f[2]]
        3.times ->(axis)
          u = (axis+1)%3
          v = (axis+2)%3
          weight = (b[u]-a[u])*(c[v]-a[v])-(b[v]-a[v])*(c[u]-a[u])
          f.each ->(id) verts[id][3+axis] += weight
    if n == nil
      verts.each ->(v)
        size = Math.sqrt(v[3]*v[3]+v[4]*v[4]+v[5]*v[5])
        if size > ~1.0e-10
          3.times ->(i) v[3+i] = v[3+i] / size
        else
          v[4] = ~1.0
    ClusterCook.new(verts,faces,leaf)
