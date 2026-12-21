use ../lib/tureal
GC.enable

-> capture(scene,folder,label)
  path = folder+"/"+label+".png"
  ccall("w_tu_begin",0x142636ff)
  scene.render(~0.5,0,0,~12.0)
  ok = ccall("w_tu_capture",path)
  ccall("w_tu_end")
  raise "Cannot capture" if !ok
  Crypto:SHA256.hexdigest(File.read_bytes(path))

-> ids(scene,id)
  scene.texture_maps(id,true).map ->(row) row[1].id

-> compare(s,folder,primary,alternate)
  s.share_maps = false
  s.load_model(0,primary)
  node = s.model(1,alternate)
  a = s.model_bounds(1)
  scale = ~3.0 / [a[3]-a[0],a[4]-a[1],a[5]-a[2]].max
  node.scale = scale
  node.place(-(a[0]+a[3])*scale / 2,-(a[1]+a[4])*scale / 2,-(a[2]+a[5])*scale / 2)
  s.camera.reset(0,0,~4.0)
  raise "Expected different texture IDs" if ids(s,0) == ids(s,1)
  reference = []
  node.visible = false
  blank = capture(s,folder,"blank")
  node.visible = true
  8.times ->(i)
    s.channel_view = i
    reference.push(capture(s,folder,"private-[i]"))
  raise "Empty image" if reference[0] == blank
  s.share_maps = true
  s.load_model(0,primary)
  s.load_model(1,alternate)
  first = ids(s,0)
  raise "Unshared texture" if first.size == 0 || first != ids(s,1)
  8.times ->(i)
    s.channel_view = i
    raise "Changed channel [i]" if reference[i] != capture(s,folder,"shared-[i]")
  s.channel_view = 0
  # Replace the original slot while the other two still share it.
  s.load_model(2,primary)
  s.load_model(0,"tests/factors.gltf")
  raise "Replacement" if ids(s,0).size > 0 || first != ids(s,1) || first != ids(s,2)
  s.release_model(2)
  raise "Lost final owner" if reference[0] != capture(s,folder,"last")
  s.load_model(1,alternate)
  raise "Self replacement" if first != ids(s,1) || reference[0] != capture(s,folder,"self")
  s.load_model(2,primary)
  s.release_model(1)
  raise "Stale entry" if ids(s,1).size > 0 || ids(s,2) != first
  node.visible = false
  s.release_model(2)
  s.release_model(0)
  << "PASS [first.size] bindings, 8 views, eviction, reuse and same-slot replacement for [File.basename(primary)]"

raise "Window" if !ccall("w_tu_open","Shared glTF textures",800,600,true)
begin
  folder = "build/maps-"+Random.uuid.to_s
  File.mkdir_p(folder)
  doc = JSON.parse(File.read("tests/pane.gltf"))
  doc["images"] = [{"uri": "cloth.png"}]
  doc["textures"] = [{"source": 0}]
  doc["materials"] = [{"doubleSided": true,"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}}]
  Raster.new(32,32,0xff9060).write_png(folder+"/cloth.png")
  path = folder+"/pane.gltf"
  other = folder+"/tinted.gltf"
  File.write(path,JSON.encode(doc))
  doc["materials"][0]["pbrMetallicRoughness"]["baseColorFactor"] = [~0.35,1,~0.5,1]
  File.write(other,JSON.encode(doc))
  scene = Tureal:Scene.new(800,600,"assets/shaders")
  compare(scene,folder,path,other)
  scene.close
  s = Tureal:Scene.new(800,600,"assets/shaders")
  s.share_maps = true
  s.load_model(0,path)
  s.load_model(1,other)
  first = ids(s,0)
  File.write(folder+"/cloth.png","invalid")
  failed = false
  begin
    s.load_model(0,path)
  rescue error
    failed = true
  raise "Bad stage committed" if !failed || ids(s,0) != first || ids(s,1) != first
  Raster.new(32,32,0x3857c8).write_png(folder+"/cloth.png")
  s.load_model(0,path)
  raise "Changed file reused" if first == ids(s,0) || first != ids(s,1)
  s.load_model(2,other)
  raise "Wrong donor" if ids(s,2) != ids(s,0)
  failed = false
  begin
    s.preview_mip(0,0,true)
  rescue error
    failed = true
  raise "Pinned shared texture" if !failed
  s.release_model(2)
  s.preview_mip(0,0,true)
  s.load_model(2,other)
  raise "Reused pinned texture" if ids(s,2) == ids(s,0)
  s.preview_mip(0,-1,true)
  s.close
  << "PASS different factors, failed staging, changed bytes, mip isolation, scene teardown"
  args = argv()
  raise "Expected pairs of models" if args.size%2 != 0
  (args.size / 2).times ->(i)
    test = Tureal:Scene.new(800,600,"assets/shaders")
    compare(test,folder,args[2*i],args[2*i+1])
    test.close
ensure
  ccall("w_tu_close")
