use ../game/app
use texture_samples

GC.enable

-> lamp(name)
  "build/compression/Models/[name]/glTF-KTX-BasisU/[name]"

# Solid red BC7 mode 6. Both endpoints are (255,1,1,255).
-> bc7_dds
  header = dds_sample()
  data = u8[164]
  128.times ->(i) data[i] = header[i]
  mip_word(data,12,4)
  mip_word(data,16,4)
  mip_word(data,20,16)
  mip_word(data,28,1)
  mip_word(data,84,0x30315844)
  mip_word(data,128,98)
  mip_word(data,132,3)
  mip_word(data,140,1)
  [192,255,31,0,0,0,254,255,1].each_with_index ->(v,i) data[148+i] = v
  data

-> packed_ktx(bc7)
  # A Zstandard frame with a checksum, and an independent zlib stream
  # encoding sixteen identical RGBA pixels.
  zstd = [40,181,47,253,36,16,129,0,0,192,255,31,0,0,0,254,255,1,0,0,0,0,0,0,0,105,82,248,240]
  zlib = [120,156,227,81,222,247,159,135,2,12,0,204,45,30,193]
  stream = bc7 ? zstd : zlib
  data = u8[104+stream.size]
  header = ktx_sample()
  12.times ->(i) data[i] = header[i]
  mip_word(data,12,bc7 ? 145 : 37)
  mip_word(data,16,1)
  mip_word(data,20,4)
  mip_word(data,24,4)
  mip_word(data,36,1)
  mip_word(data,40,1)
  mip_word(data,44,bc7 ? 2 : 3)
  mip_word(data,80,104)
  mip_word(data,88,stream.size)
  mip_word(data,96,bc7 ? 16 : 64)
  stream.each_with_index ->(v,i) data[104+i] = v
  data

-> test_codecs
  [bc7_dds(),packed_ktx(true),packed_ktx(false)].each_with_index ->(buffer,i)
    t = Tureal:TextureLayout.recognize(buffer)
    if i < 2
      payload = Tureal:TextureData.new(t,128,false)
      raise "changed BC7" if payload.format != 7 || payload.levels[0] != bc7_dds().slice(148,16)
    rgba = Tureal:TextureData.new(t,0,false).levels.first
    expected = i < 2 ? [255,1,1,255] : [12,35,190,255]
    64.times ->(j)
      raise "decoder [i], byte [j] got [rgba[j]]" if rgba[j] != expected[j%4]
    if i != 0
      buffer[buffer.size-1] = 0
      failed = false
      begin
        Tureal:TextureData.new(t,0,false)
      rescue error
        failed = true
      raise "corrupt stream" if !failed
  << "PASS DX10 DDS, Zstandard KTX2, BC7 passthrough and fallback, zlib, checksum failures"

-> dual_source(preview)
  file = "build/compression/dual.glb"
  doc = JSON.parse(File.read("tests/pane.gltf"))
  geometry = base64_decode(doc["buffers"][0]["uri"].split(",")[1])
  png = File.read_bytes("assets/models/cutter.png")
  ktx = File.read_bytes(lamp("StainedGlassLamp") + "_base_basecolor.ktx2")
  pad = u8[(4-png.size%4)%4]
  off = geometry.size+png.size+pad.size
  n = off+ktx.size
  tail = u8[(4-n%4)%4]
  doc["buffers"] = [{"byteLength": n}]
  doc["bufferViews"].push({"buffer": 0,"byteOffset": geometry.size,"byteLength": png.size})
  doc["bufferViews"].push({"buffer": 0,"byteOffset": off,"byteLength": ktx.size})
  doc["images"] = [{"bufferView": 2,"mimeType": "image/png"},{"bufferView": 3,"mimeType": "image/ktx2"}]
  doc["extensionsUsed"] = ["KHR_texture_basisu"]
  doc["textures"] = [{"source": 0,"extensions": {"KHR_texture_basisu": {"source": 1}}}]
  doc["materials"][0]["pbrMetallicRoughness"] = {"baseColorTexture": {"index": 0}}
  text = JSON.encode(doc)
  while text.size%4 != 0
    text += " "
  header = u8[20]
  bin = u8[8]
  mip_word(header,0,0x46546c67)
  mip_word(header,4,2)
  mip_word(header,8,28+text.size+n+tail.size)
  mip_word(header,12,text.size)
  mip_word(header,16,0x4e4f534a)
  mip_word(bin,0,n+tail.size)
  mip_word(bin,4,0x004e4942)
  File.open(file,"wb") ->(stream)
    [header,text,bin,geometry,png,pad,ktx,tail].each ->(part) stream.write(part)
  preview.open(file)
  s = preview.scene
  t = s.texture_info(0,0,1)
  raise "PNG chosen over Basis" if t.width != 2048 || t.count != 12
  # Compatible GLBs can share a transcode including all authored mips.
  # Switching to decoded storage must start a distinct resident set.
  shared = Tureal:Scene.new(1280,800,"assets/shaders")
  begin
    shared.share_maps = true
    shared.load_model(0,file)
    shared.load_model(1,file)
    first = shared.texture_info(0,0,1)
    second = shared.texture_info(1,0,1)
    raise "Shared Basis chain" if first.id != second.id || second.count != 12 || second.bytes != t.bytes
    shared.upload.compressed = false
    shared.load_model(2,file)
    shared.load_model(3,file)
    plain = shared.texture_info(2,0,1)
    raise "Decoded Basis chain" if plain.id == first.id || plain.count != 12 || plain.id != shared.texture_info(3,0,1).id
    shared.release_model(0)
    raise "Destroyed shared Basis texture" if shared.texture_info(1,0,1).bytes != first.bytes
    raise "Incorrect transcode reuse" if shared.resident_maps.hits != 2
    << "PASS shared Basis mip chains, decoded storage isolation and original owner release"
  ensure
    shared.close
  File.open(file,"r+b") ->(stream)
    stream.seek(28+text.size+off)
    stream.write("bad!")
  preview.try_open(file)
  raise "lost model" if preview.notice == "" || preview.scene != s || s.texture_info(0,0,1).id != t.id
  << "PASS embedded GLB prefers Basis over PNG and retains the model on malformed reload"

# Compare an isolated channel in the source and transcode. Skip alpha.
-> squared_plane(a,b,n,c,d) (u8[] u8[] i64 i64 i64) i64
  i = 0 ## i64
  total = 0 ## i64
  while i < n
    dx = a[i+c]-b[i+d]
    total += dx*dx
    i += 4
  total

-> check_planes(name)
  dir = File.dirname(lamp(name))
  File.children(dir).sort.each ->(file)
    if file.ends_with?(".ktx2")
      layout = Tureal:TextureLayout.recognize(File.read_bytes(dir + "/" + file))
      source = Tureal:TextureData.new(layout,0,false)
      raise "Missing mip" if source.levels.size != layout.levels.size
      normal = file.include?("normal")
      packed = file.include?("occlusion")
      if layout.basis == "UASTC" && (normal || packed)
        target = Tureal:TextureData.new(layout,48,normal,packed)
        raise "Wrong channel encoding" if target.format != (normal ? 5 : 4)
        channels = normal ? [0,1] : [0,1,2]
        channels.each ->(channel)
          blocks = normal ? target.levels : target.component(channel)
          ref = source.levels.first
          actual = target.unpack(blocks.first,target.format,layout.width,layout.height)
          mse = squared_plane(ref,actual,ref.size,channel,normal ? channel : 0)*~4.0 / ref.size
          raise "Channel [channel] error [mse] on [file]" if mse > ~25.0
  << "PASS [name] all mip levels, BC4 scalar planes and BC5 normal channels"

-> block_maps(preview)
  ["dds","ktx2"].each ->(ext)
    file = "build/compression/paint." + ext
    data = ext == "dds" ? dds_sample() : ktx_sample()
    File.write_bytes(file,data)
    preview.open(file)
    s = preview.scene
    s.channel_view = 1
    info = s.texture_info(0)
    raise "mip count" if info.count != 4 || info.width != 8 || info.height != 8
    if (s.upload.capabilities & 2) != 0
      raise "compressed storage" if info.format != "BC1" || info.bytes != 56
    [[255,0,0],[0,255,0],[0,0,255],[255,255,255]].each_with_index ->(rgb,level)
      preview.textures.move(1)
      raise "selected mip" if preview.textures.mip != level
      path = "build/compression/[ext]-[level].png"
      preview.frame(path)
      image = png_decode(File.read_bytes(path))
      index = 4*(image.width*(image.height / 2)+image.width / 2-150)
      3.times ->(j)
        raise "mip [level] wrong color [j] [image.rgba[index+j]]" if (image.rgba[index+j]-rgb[j]).abs > 3
    preview.textures.move(1)
    raise "mip wrap" if preview.textures.mip != -1
    preview.cycle_repeat
    preview.open("tests/parameters.fs")
    preview.textures.select(2)
    preview.scene.channel_view = 1
    preview.compare_storage
    raise "decode toggle" if preview.scene.upload.compressed || preview.textures.bytes != 340
    raise "lost preview" if preview.textures.mip != 2 || preview.scene.channel_view != 1
    raise "lost settings" if !preview.custom || preview.repeat != 2 || !preview.retiled
    s = preview.scene
    info = s.texture_info(0)
    File.write_bytes(file,data.slice(0,data.size-1))
    preview.compare_storage
    raise "bad reload" if preview.notice == "" || preview.scene != s || s.texture_info(0).id != info.id
    raise "lost decoded mode" if s.upload.compressed || preview.textures.mip != 2
    File.write_bytes(file,data)
  << "PASS authored red, green, blue and white mips on GPU, inspection, wrap and failed replacement"

# Render the same geometry twice. Ignore inspector text, sky, and controls.
-> errors(a,b,width,height,sums) (u8[] u8[] i64 i64 i64[]) i64
  total = 0 ## i64
  samples = 0 ## i64
  y = 130 ## i64
  while y < height-55
    x = 0 ## i64
    while x < width-310
      i = 4*(y*width+x)
      if a[i] != 18 || a[i+1] != 37 || a[i+2] != 49
        c = 0 ## i64
        while c < 3
          delta = a[i+c]-b[i+c]
          total += delta*delta
          c += 1
        samples += 3
      x += 1
    y += 1
  sums[0] = samples
  total

-> views(preview,name)
  results = []
  [0,1,3,4,5,6].each ->(view)
    preview.scene.channel_view = view
    path = "build/compression/[name]-[view].png"
    preview.frame(path)
    results.push(png_decode(File.read_bytes(path)))
  results

-> compare_lamp(preview,name)
  path = lamp(name)+".gltf"
  preview.open(path)
  s = preview.scene
  report = preview.textures
  raise "texel data" if report.bytes == 0 || report.levels != 12
  if name == "StainedGlassLamp"
    raise "repeated storage" if s.texture_info(0,0,1).id != s.texture_info(0,0,9).id
  fast = views(preview,name)
  preview.compare_storage
  plain = preview.textures
  raise "compare failed" if preview.scene.upload.compressed || preview.scene.channel_view != 6
  if (preview.scene.upload.capabilities & 8) != 0
    raise "no storage saving" if report.bytes >= plain.bytes
  reference = views(preview,name+"-rgba")
  preview.compare_storage
  raise "restore blocks" if !preview.scene.upload.compressed || preview.textures.bytes != report.bytes
  differences = []
  fast.each_with_index ->(image,i)
    sums = i64[1]
    total = errors(image.rgba,reference[i].rgba,image.width,image.height,sums)
    raise "missing model" if sums[0] < 24000
    rms = Math.sqrt(total.to_f / sums[0])
    differences.push((rms*100).round / ~100.0)
    raise "render discrepancy [name] [i] [differences]" if rms > ~12.0
  << "PASS [name] [report.count] maps, [plain.bytes] to [report.bytes] bytes, channel RMS [differences]"

-> transfer
  root = "build/compression/session-" + Random.uuid.to_s
  a = Tidelight:App.new("assets",root,true)
  a.act("edit")
  a.drop(lamp("AnisotropyBarnLamp") + ".gltf")
  a.inspection("place")
  a.place(143)
  a.place(127)
  a.act("select")
  a.place(127)
  maps = root+"/material"
  File.mkdir_p(maps)
  ["BaseColor","NormalGL","ORM"].each_with_index ->(label,i)
    part = ["basecolor","normal","occlusion-rough-metal"][i]
    src = lamp("StainedGlassLamp")+"_base_"+part+".ktx2"
    File.write_bytes(maps+"/Lamp_"+label+".ktx2",File.read_bytes(src))
  a.drop(maps)
  a.inspector.frame("build/compression/folder.png")
  a.inspection("apply")
  a.act("export")
  level = a.session.level
  raise "material selection" if level.props[127].surface == nil || level.props[143].surface != nil
  raise "dependency list" if level.dependencies.size != 2
  chart = a.session.last_export + "/chart.isle"
  b = Tidelight:App.new("assets",root+"-other",true)
  b.act("edit")
  b.drop(chart)
  raise "chart contents" if b.session.level.encode != level.encode
  raise "model or material lost" if b.scenery.missing != 0 || b.scenery.surfaces.missing != 0
  b.act("test")
  b.frame("build/compression/test.png")
  raise "playtest" if b.session.mode != "test"
  << "Compressed export [chart]"
  << "PASS imported glTF with Basis extension, KTX2 folder override, editor transfer and playtest"

test_codecs()
check_planes("AnisotropyBarnLamp")
check_planes("StainedGlassLamp")
raise "window" if !ccall("w_tu_open","Texture checks",1280,800,true)
begin
  preview = Tureal:Inspector.new(Tureal:Hud.new,"assets","../../spec/fixtures/codec/bc1.dds")
  block_maps(preview)
  dual_source(preview)
  compare_lamp(preview,"AnisotropyBarnLamp")
  compare_lamp(preview,"StainedGlassLamp")
  preview.close
  transfer()
ensure
  ccall("w_tu_close")
