use ../lib/resident_maps

folder = File.join(Env.get("TMPDIR") || "/tmp","map-set-"+Random.uuid.to_s)
File.mkdir_p(folder)
begin
  doc = JSON.parse(File.read(File.join(__DIR__,"../tests/pane.gltf")))
  path = folder+"/scene.gltf"
  image = File.read_bytes(File.join(__DIR__,"../assets/models/cutter.png"))
  File.write_bytes(folder+"/palette.png",image)
  doc["images"] = [{"uri": "palette.png"}]
  doc["textures"] = [{"source": 0}]
  doc["materials"] = [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0},"metallicFactor": ~0.5}}]
  File.write(path,JSON.encode(doc))
  maps = Tureal:ResidentMaps.new
  source = Tureal:Gltf.new(path)
  key = maps.signature(source,true)
  raise "Missing signature" if key == nil || maps.find(key) != nil
  source.document["extensionsUsed"] = ["KHR_materials_variants"]
  raise "Unsupported layout" if maps.signature(source,true) != nil
  source.document.delete("extensionsUsed")
  ["animations","skins"].each ->(section)
    source.document[section] = [{}]
    raise "Dynamic layout" if maps.signature(source,true) != nil
    source.document.delete(section)
  source.document["accessors"][0]["sparse"] = {}
  raise "Sparse layout" if maps.signature(source,true) != nil
  source.document["accessors"][0].delete("sparse")
  raise "Compression" if maps.signature(source,false) == key
  maps.publish(0,key,false)
  raise "Slot zero" if maps.find(key) != 0
  maps.publish(5,key,true)
  maps.release(0)
  raise "First owner" if maps.find(key) != 5 || maps.hits != 1
  maps.publish(5,nil,false)
  raise "Replaced owner" if maps.find(key) != nil || maps.find(nil) != nil
  before = JSON.encode(source.document)
  maps.write_geometry(source,folder+"/bare.glb")
  bare = Tureal:Gltf.new(folder+"/bare.glb")
  raise "Mutated manifest" if JSON.encode(source.document) != before
  raise "Retained images" if bare.document["images"] != nil || bare.materials[0].maps[0] != nil || maps.signature(bare,true) != nil
  raise "Lost factor" if bare.materials[0].factors[0] != ~0.5
  a = Tureal:GltfData.new(source)
  b = Tureal:GltfData.new(bare)
  raise "Damaged vertices" if a.accessor(0,"VEC3",3) != b.accessor(0,"VEC3",3)
  raise "Damaged indices" if a.indices(3) != b.indices(3)
  doc["images"][0]["uri"] = "data:image/png;base64,"+base64_encode(image)
  doc["materials"][0]["pbrMetallicRoughness"]["metallicFactor"] = 0
  File.write(path,JSON.encode(doc))
  raise "Different packing or factor" if maps.signature(Tureal:Gltf.new(path),true) != key
  doc["samplers"] = [{"wrapS": 33071}]
  doc["textures"][0]["sampler"] = 0
  File.write(path,JSON.encode(doc))
  raise "Merged samplers" if maps.signature(Tureal:Gltf.new(path),true) == key
  doc["textures"][0].delete("sampler")
  doc["materials"] = [{"normalTexture": {"index": 0}}]
  File.write(path,JSON.encode(doc))
  raise "Merged channel roles" if maps.signature(Tureal:Gltf.new(path),true) == key
  File.write(folder+"/palette.png","changed")
  raise "Stale digest" if maps.signature(source,true) == key
  << "PASS content, sampler, compression, bindings, factors, compact geometry and owner tracking"
ensure
  File.children(folder).each ->(name) File.delete(folder+"/"+name)
  File.rmdir(folder)
