use ../lib/cluster_import
use ../lib/cluster_tree
use ../lib/cluster_storage
use ../lib/cluster_selection
use ../lib/lens

+ ClusterCopy
  rw :x, :visible
  ro :y, :z, :scale, :yaw
  -> new(@x,@scale)
    @y = ~0.0
    @z = ~0.0
    @yaw = ~0.0
    @visible = true

path = File.join(Env.get("TMPDIR") || "/tmp","tureal-"+Random.uuid.to_s+".tmg")
begin
  # A tessellated sheet with boundaries that cross most tree cuts.
  vertices = []
  faces = []
  13.times ->(z)
    13.times ->(x)
      vertices.push([x.to_f,~0.0,z.to_f,~0.0,~1.0,~0.0,x / ~12.0,z / ~12.0,0xffffffff])
      if x < 12 && z < 12
        k = z*13+x
        faces.push([k,k+13,k+1])
        faces.push([k+1,k+13,k+14])
  cook = Tureal:ClusterCook.new(vertices,faces,32)
  cook.write(path)
  tree = Tureal:ClusterTree.new(path)
  raise "Tree size" if tree.count != 31 || tree.triangles != 288 || cook.root_triangles >= 288
  root = tree.nodes.last
  raise "Invalid displacement" if root[7] <= 0 || root[8] != 288
  raise "Incorrect bounds" if root[5][0] != ~6.0 || root[5][2] != ~6.0
  cut = Tureal:ClusterSelection.new(tree,31)
  eye = Tureal:Lens.new(6,15,16,6,0,6,50)
  cut.select(eye,720,480,~0.0,0,0,0,1,0,8)
  raise "Odd cut" if cut.count != 7 || cut.order[0] != tree.count
  3.times ->(i)
    left = cut.order[2*i+1]
    right = cut.order[2*i+2]
    parent = tree.nodes.select(->(p) p != nil && p[0] == left && p[1] == right)
    raise "Partial sibling" if parent.size != 1
  cut.select(eye,720,480,~0.0,0,0,1000,1,0,31)
  raise "Off camera" if cut.count != 1 || cut.status[tree.count] != 1
  (tree.count-1).times ->(i)
    raise "Stale cut" if cut.status[i+1] != 0
  cut.select(eye,720,480,~1.0e20,0,0,0,1,0,31)
  raise "Coarse" if cut.count != 1
  << "PASS projected error, complete sibling pairs and stale cut removal"
  # Splits are stored in the bounded request order. A sole on-camera
  # placement must retain every split, including ties at the limit.
  copy = ClusterCopy.new(0,1)
  tiny = ClusterCopy.new(0,~0.000001)
  [1,8,31].each ->(limit)
    cut.select(eye,720,480,~0.0,0,0,1000,1,0,limit,[tiny,copy])
    raise "Copy count" if cut.active != 3
    [0,1,2].each ->(index)
      marks = cut.local(index)
      cut.count.times ->(i)
        id = cut.order[i]
        raise "Split owner" if (marks[id] == 2) != (index == 2 && cut.status[id] == 2)
  tiny.visible = false
  cut.select(eye,720,480,~0.0,0,0,0,1,0,9,[tiny,copy])
  raise "Hidden copy" if cut.active != 2
  2.times ->(index)
    marks = cut.local(index)
    cut.count.times ->(i)
      id = cut.order[i]
      raise "Equal score tie" if (marks[id] == 2) != (cut.status[id] == 2)
  << "PASS mixed scale, hidden and offscreen placements, equal scores and changing limits"
  # The child of a low-error parent can have a higher projected score.
  # Two placements own different branches. Both require the root.
  order = i64[7]
  splits = i32[3]
  errors = f64[14]
  needs = u8[8]
  [7,5,6,1,2,3,4].each_with_index ->(id,i) order[i] = id
  3.times ->(i) splits[i] = i
  errors[0] = ~1.0
  errors[1] = ~6.0
  errors[2] = ~8.0
  errors[5] = ~7.0
  tu_cluster_local(order,7,splits,needs,errors,2,0,~6.0)
  raise "Missing ancestor" if needs[7] != 2 || needs[5] != 2 || needs[6] != 0
  tu_cluster_local(order,7,splits,needs,errors,2,1,~6.0)
  raise "Crossed branches" if needs[7] != 2 || needs[5] != 0 || needs[6] != 2
  << "PASS nonmonotone scores, independent branches and ancestor closure"
  # Fill a tiny pool in both directions and check that no two live
  # payloads ever overlap, even when a slot changes size class.
  pool = Tureal:ClusterStorage.new(tree,5,0)
  tight = Tureal:ClusterStorage.new(tree,31,pool.bytes)
  raise "Ceiling" if tight.capacity < 5 || tight.bytes > pool.bytes
  root_bytes = 36*((tree.bytes(tree.count)+35) / 36)
  tiny = Tureal:ClusterStorage.new(tree,31,root_bytes)
  raise "Root only" if tiny.capacity != 1 || tiny.bytes != root_bytes
  failed = false
  begin
    Tureal:ClusterStorage.new(tree,5,root_bytes-1)
  rescue err
    failed = true
  raise "Overspent" if !failed
  ranges = [[pool.destination(tree.count,0),root_bytes]]
  pool.commit(tree.count,0)
  2.times ->(pass)
    (tree.count-1).times ->(i)
      id = pass == 0 ? i+1 : tree.count-1-i
      idx = 1+i%4
      a = pool.destination(id,idx)
      raise "Consumed before upload" if pool.destination(id,idx) != a
      b = a+tree.bytes(id)
      raise "Overflow" if a%36 != 0 || a < 0 || b > pool.bytes
      ranges.each_with_index ->(range,j)
        raise "Overlap" if j != idx && b > range[0] && a < range[1]
      pool.commit(id,idx)
      if idx == ranges.size
        ranges.push([a,b])
      else
        ranges[idx] = [a,b]
  << "PASS aligned cluster blocks, ceiling, root fallback and slot reuse"
  # Every perimeter vertex must remain reachable even at root detail.
  File.open(path,"rb") ->(file)
    file.seek(root[4])
    bytes = file.read(root[2]*36)
    perimeter = 0
    root[2].times ->(i)
      x = bytes.byte_at(i*36+3)
      z = bytes.byte_at(i*36+11)
      xmax = x == 65 && bytes.byte_at(i*36+2) == 64
      zmax = z == 65 && bytes.byte_at(i*36+10) == 64
      perimeter += 1 if x == 0 || z == 0 || xmax || zmax
    raise "Open boundary moved" if perimeter != 48
  File.open(path,"r+b") ->(file)
    file.seek(12)
    file.write("BAD!")
  failed = false
  begin
    Tureal:ClusterTree.new(path)
  rescue err
    failed = true
  raise "Invalid child accepted" if !failed
  << "PASS cluster hierarchy, boundary locks, displacement, coverage and malformed links"
  source = __DIR__+"/../tests/factors.gltf"
  Tureal:ClusterImport.new(source).load(0,2).write(path)
  raise "Non-indexed primitive" if Tureal:ClusterTree.new(path).triangles != 1
  doc = JSON.parse(File.read(source))
  doc["materials"] = [{},{}]
  doc["buffers"].push({"byteLength": 6,"uri": "data:application/octet-stream;base64,AAABAAIA"})
  doc["bufferViews"].push({"buffer": 1,"byteLength": 6})
  doc["accessors"].push({"bufferView": 1,"componentType": 5123,"count": 3,"type": "SCALAR"})
  primitive = doc["meshes"][0]["primitives"][0]
  primitive["indices"] = 4
  primitive["attributes"].delete("NORMAL")
  File.write(path+".gltf",JSON.encode(doc))
  Tureal:ClusterImport.new(path+".gltf").load.write(path)
  tree = Tureal:ClusterTree.new(path)
  raise "Indexed primitive" if tree.triangles != 1 || tree.count != 1
  File.open(path,"rb") ->(file)
    file.seek(tree.nodes.last[4]+20)
    raw = file.read(4)
    raise "Generated normal" if raw.byte_at(2) != 128 || raw.byte_at(3) != 63
  doc["buffers"][1]["uri"] = "data:application/octet-stream;base64,AAABAAQA"
  File.write(path+".gltf",JSON.encode(doc))
  failed = false
  begin
    Tureal:ClusterImport.new(path+".gltf").load
  rescue err
    failed = true
  raise "Invalid index accepted" if !failed
  << "PASS glTF primitive selection, generated normals, indices and invalid references"
ensure
  File.delete(path+".gltf") if File.file?(path+".gltf")
  File.delete(path) if File.file?(path)
