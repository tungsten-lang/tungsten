use ../lib/gltf

-> expect_invalid(path)
  failed = false
  begin
    Tureal:Gltf.new(path)
  rescue error
    failed = true
  raise "accepted invalid glTF" if !failed

model = Tureal:Gltf.new(__DIR__ + "/../tests/factors.gltf")
values = model.factors
raise "materials" if values.size != 2
raise "scalar" if (values[0][0]-~0.7).abs > ~0.00001 || (values[0][1]-~0.3).abs > ~0.00001
raise "emission" if values[0][2] != ~0.5 || values[0][3] != ~0.0 || values[0][4] != ~0.25
raise "zero factors" if values[1] != [~0.0,~0.0,~0.0,~0.0,~0.0]

root = File.join(Env.get("TMPDIR") || "/tmp","tureal-gltf-" + Random.uuid.to_s)
File.mkdir_p(root)
path = root + "/test.gltf"
binary = root + "/test.glb"
begin
  doc = {"asset": {"version": "2.0"}, "materials": [{}]}
  text = JSON.encode(doc)
  while text.size % 4 != 0
    text += " "
  # A JSON-only GLB. The test document and container both fit in 127 bytes.
  zeros = "\0\0\0"
  bytes = "glTF" + (2).chr + zeros + (text.size + 20).chr + zeros + text.size.chr + zeros + "JSON" + text
  File.write(binary,bytes)
  raise "binary defaults" if Tureal:Gltf.new(binary).factors.first != [~1.0,~1.0,~0.0,~0.0,~0.0]
  File.write(binary,bytes.slice(0,bytes.size-1))
  expect_invalid(binary)
  File.write(binary,bytes.replace("JSON","BIN "))
  expect_invalid(binary)
  [2,-1,"0.5",nil].each ->(bad)
    doc["materials"] = [{"pbrMetallicRoughness": {"roughnessFactor": bad}}]
    File.write(path,JSON.encode(doc))
    expect_invalid(path)
  << "PASS glTF factors, GLB metadata, defaults and malformed factors"
  props = {"doubleSided": true, "alphaMode": "MASK", "alphaCutoff": ~0.25, "occlusionTexture": {"index": 0, "strength": ~0.5}, "normalTexture": {"index": 0, "scale": -1}}
  doc["materials"] = [props,{"alphaMode": "BLEND"},{}]
  doc["textures"] = [{"source": 0}]
  doc["images"] = [{"uri": "data:image/png;base64,AQID"}]
  File.write(path,JSON.encode(doc))
  gltf = Tureal:Gltf.new(path)
  m = gltf.materials[0]
  raise "mask" if !m.two_sided || m.mode != 1 || m.cutoff != ~0.25
  raise "map settings" if m.occlusion != ~0.5 || m.normal_scale != -~1.0
  raise "alpha" if gltf.materials[1].mode != 2 || gltf.materials[2].mode != 0 || gltf.materials[2].two_sided
  pixels = gltf.image_bytes(gltf.image_index(m.maps[4]))
  raise "glTF data URI" if pixels.size != 3 || pixels[0] != 1 || pixels[2] != 3
  doc["images"].push({"uri": "coat.ktx2","mimeType": "image/ktx2"})
  extension = {"KHR_texture_basisu": {"source": 1}}
  doc["textures"] = [{"source": 0,"extensions": extension},{"extensions": extension}]
  File.write(path,JSON.encode(doc))
  basis = Tureal:Gltf.new(path)
  2.times ->(i)
    ref = {"index": i}
    raise "Basis source" if !basis.basis_image?(ref) || basis.image_index(ref) != 1
  << "PASS KHR_texture_basisu source with and without PNG fallback"
  bad = [{"alphaMode": "SCREEN"},{"alphaCutoff": ~0.5},{"alphaMode": "MASK","alphaCutoff": -1},{"doubleSided": "false"},{"occlusionTexture": {"strength": 2}},{"pbrMetallicRoughness": {"baseColorFactor": [1,1,1]}}]
  bad.each ->(entry)
    doc["materials"] = [entry]
    File.write(path,JSON.encode(doc))
    expect_invalid(path)
  << "PASS coverage, two-sided and map controls, embedded bytes, invalid settings"
ensure
  File.delete(path) if File.file?(path)
  File.delete(binary) if File.file?(binary)
  File.rmdir(root)
