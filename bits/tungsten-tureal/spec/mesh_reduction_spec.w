use ../lib/mesh_reduction

vertices = []
faces = []
boundary = []
9.times ->(z)
  9.times ->(x)
    index = z*9+x
    height = x == 4 && z == 4 ? ~3.0 : ~0.0
    vertices.push([x.to_f,height,z.to_f,~0.0,~1.0,~0.0,x / ~8.0,z / ~8.0,0xffffffff])
    boundary.push(index) if x == 0 || x == 8 || z == 0 || z == 8
    if x < 8 && z < 8
      faces.push([index,index+9,index+1])
      faces.push([index+1,index+9,index+10])
result = Tureal:MeshReduction.new(vertices,faces,50)
raise "Source mutated" if faces.size != 128 || vertices.size != 81
raise "Reduction [result.faces.size]" if result.faces.size != 64
raise "Unstable" if Tureal:MeshReduction.new(vertices,faces,50).faces != result.faces
kept = {}
result.faces.each ->(f)
  a,b,c = vertices[f[0]],vertices[f[1]],vertices[f[2]]
  raise "Flipped UV" if (b[6]-a[6])*(c[7]-a[7]) >= (c[6]-a[6])*(b[7]-a[7])
  f.each ->(id) kept[id] = true
boundary.each ->(i) raise "Lost boundary" if !kept[i]
raise "Lost peak" if !kept[40]
raise "Flat patch" if kept.size != 49
# No legal contraction exists at a split material boundary.
split = [[0,9,1],[1,9,10]]
raise "Seam" if Tureal:MeshReduction.new(vertices,split,10).faces != split
# A repeated corner locks that vertex. Keep the original face and its
# source index, including when other parts of the mesh contract.
extra = faces+[[0,0,1]]
partial = Tureal:MeshReduction.new(vertices,extra,50)
raise "Degenerate face changed" if partial.faces.last != extra.last || partial.ids.last != 128 || partial.faces.size != 65
paint = vertices.map ->(v) v.dup
paint.each_with_index ->(v,i) v[8] = i
raise "Merged distinct colors" if Tureal:MeshReduction.new(paint,faces,25).faces != faces
raise "Mirrored UV" if result.valid_uv(vertices[0],vertices[20],vertices[9],vertices[10])
# A low percentage must not flatten a curved surface, even when many
# disconnected, fully locked triangles compete for the budget.
arch = vertices.map ->(v)
  p = v.dup
  dx = (v[0]-4) / ~4.0
  dz = (v[2]-4) / ~4.0
  p[1] = ~2.0-dx*dx-dz*dz
  p
rounded = Tureal:MeshReduction.new(arch,faces,1)
raise "Curved patch lost" if rounded.faces.size < 48 || rounded.faces.size > 128
rounded.faces.each ->(f)
  a,b,c = arch[f[0]],arch[f[1]],arch[f[2]]
  x = (a[0]+b[0]+c[0]) / ~3.0-4
  z = (a[2]+b[2]+c[2]) / ~3.0-4
  exact = ~2.0-(x*x+z*z) / 16
  raise "Excess sag" if exact-(a[1]+b[1]+c[1]) / 3 > ~0.09
[0,100,~0.5].each ->(bad)
  failed = false
  begin
    Tureal:MeshReduction.new(vertices,faces,bad)
  rescue error
    failed = true
  raise "Invalid target" if !failed
<< "PASS quadric reduction, peak retention, winding, boundaries, determinism and input checks"
