use ../lib/reduced_model

-> remove_fixture(dir)
  if File.directory?(dir)
    File.children(dir).each ->(name)
      remove_fixture(dir+"/"+name) if name != "." && name != ".."
    File.rmdir(dir)
  elsif File.file?(dir)
    File.delete(dir)

-> put_float(bytes,i,value)
  bits = raw_f32_to_bits(value ## f32) ## u64
  4.times ->(j) bytes[i+j] = (bits >> (8*j)) & 255

# Two materials share an unindexed, interleaved surface. Retain the
# exact byte representation of normalized UV, tangent and color inputs.
root = File.join(Env.get("TMPDIR") || "/tmp","detail-"+Random.uuid.to_s)
begin
  File.mkdir_p(root)
  points = []
  obj = ["mtllib patch.mtl","o Cloth","usemtl Canvas"]
  7.times ->(y)
    7.times ->(x)
      obj.push("v [x] [y] 0")
      obj.push("vt [x / ~6.0] [y / ~6.0]")
      if x < 6 && y < 6
        a = 7*y+x
        points += [a,a+1,a+7,a+1,a+8,a+7]
  obj.push("vn 0 0 1")
  obj.push("vn 0 0 -1")
  (points.size / 3).times ->(i)
    a,b,c = points[3*i]+1,points[3*i+1]+1,points[3*i+2]+1
    obj.push("f [a]/[a]/1 [b]/[b]/1 [c]/[c]/1")
    obj.push("f [c]/[c]/2 [b]/[b]/2 [a]/[a]/2")
  File.write(root+"/cloth.obj",obj.join("\n")+"\n")
  File.write(root+"/patch.mtl","newmtl Canvas\nmap_Kd weave.png\n")
  sample = File.read_bytes(File.join(__DIR__,"../assets/models/cutter.png"))
  File.write_bytes(root+"/weave.png",sample)
  library = Tureal:Library.new(root+"/library")
  key = library.add(root+"/cloth.obj")
  reduced = Tureal:ReducedModel.from_library(library,key,50)
  raise "Both sides" if reduced.before != 144 || reduced.after != 72 || key == reduced.key
  raise "Lost sidecar" if library.checked(reduced.key).files.size != 3
  raise "Mutated input" if File.read(library.path(key)) != File.read(root+"/cloth.obj")
  raise "Nondeterministic OBJ" if Tureal:ReducedModel.from_library(library,key,50).key != reduced.key
  raise "OBJ normals" if !File.read(library.path(reduced.key)).include?("vn 0 0 -1")
  File.write(root+"/small.obj","v 0 0 0\nv 0 1 0\nv 1 0 0\nf -3 -2 -1\n")
  small = Tureal:ReducedModel.from_library(library,library.add(root+"/small.obj"),50)
  raise "Irreducible mesh" if small.key != nil || small.before != 1 || small.after != 1

  bytes = u8[48*points.size]
  points.each_with_index ->(k,i)
    start = 48*i
    put_float(bytes,start,(k%7).to_f)
    put_float(bytes,start+4,(k / 7).to_f)
    put_float(bytes,start+20,~1.0)
    put_float(bytes,start+24,~1.0)
    put_float(bytes,start+36,-~1.0)
    bytes[start+41] = (k%7)*40
    bytes[start+43] = (k / 7)*40
    bytes[start+44] = 251
    bytes[start+47] = 255
  File.write_bytes(root+"/mesh.bin",bytes)
  attrs = {"POSITION": 0,"NORMAL": 1,"TANGENT": 2,"TEXCOORD_0": 3,"COLOR_0": 4}
  access = []
  [[0,5126,"VEC3"],[12,5126,"VEC3"],[24,5126,"VEC4"],[40,5123,"VEC2"],[44,5121,"VEC4"]].each ->(row)
    access.push({"bufferView": 0,"byteOffset": row[0],"componentType": row[1],"type": row[2],"count": points.size,"normalized": row[1] != 5126})
  access[0]["min"] = [0,0,0]
  access[0]["max"] = [6,6,0]
  doc = {"asset": {"version": "2.0"},"buffers": [{"uri": "mesh.bin","byteLength": bytes.size}],"bufferViews": [{"buffer": 0,"byteLength": bytes.size,"byteStride": 48}],"accessors": access}
  doc["scene"] = 0
  doc["scenes"] = [{"nodes": [0]}]
  doc["nodes"] = [{"mesh": 0,"translation": [~0.25,1,2]}]
  doc["meshes"] = [{"primitives": [{"attributes": attrs,"material": 0},{"attributes": attrs,"material": 1}]}]
  doc["images"] = [{"uri": "weave.png"}]
  doc["textures"] = [{"source": 0}]
  doc["materials"] = [{"alphaMode": "MASK","alphaCutoff": ~0.25,"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}},{"doubleSided": true}]
  File.write(root+"/patch.gltf",JSON.encode(doc))
  key = library.add(root+"/patch.gltf")
  output = Tureal:ReducedModel.from_library(library,key,50)
  raise "Expected GLB" if !output.key.ends_with?(".glb") || output.after != 72 || output.before != 144
  raise "External dependencies" if library.checked(output.key,true).files.size != 1
  model = Tureal:Gltf.new(library.path(output.key))
  raise "Texture changed" if Crypto:SHA256.hexdigest(model.image_bytes(0)) != Crypto:SHA256.hexdigest(sample)
  raise "Lost material" if model.materials[0].cutoff != ~0.25 || !model.materials[1].two_sided
  raise "Transform" if model.document["nodes"][0]["translation"][0].to_f != ~0.25
  data = Tureal:GltfData.new(model)
  model.document["meshes"][0]["primitives"].each_with_index ->(prim,i)
    raise "Material binding" if prim["material"] != i
    ids = data.indices(prim["indices"])
    attr = prim["attributes"]
    v = data.accessor(attr["POSITION"],"VEC3",3)
    t = data.accessor(attr["TANGENT"],"VEC4",4)
    raise "Indexing" if ids.size != 108 || ids.max >= v.size || v.size >= 49
    raise "Handedness" if t[0][3] != -~1.0
    coords = Tureal:VertexChannel.new(model,attr["TEXCOORD_0"],{})
    colors = Tureal:VertexChannel.new(model,attr["COLOR_0"],{})
    v.each_with_index ->(p,j)
      uv = coords.coordinates(j)
      raise "Wrong sample" if (uv[0]-p[0]*10240 / ~65535.0).abs > ~0.00001 || (uv[1]-p[1]*10240 / ~65535.0).abs > ~0.00001
      raise "Changed color" if colors.signature(j) != 0xfb0000ff
  rig = library.add(File.join(__DIR__,"../tests/rig.gltf"))
  failed = false
  begin
    Tureal:ReducedModel.from_library(library,rig,50)
  rescue error
    failed = true
  raise "Skinned reduction" if !failed
  << "PASS two-sided OBJ, texture transfer, unindexed glTF, compact GLB, tangent, UV, color, material and transform retention"
ensure
  remove_fixture(root)
