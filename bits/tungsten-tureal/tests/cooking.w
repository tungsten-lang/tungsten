use ../game/app

GC.enable

-> channel_loss(source,decoded,c,target,n) (u8[] u8[] i64 i64 i64) i64
  sum = 0 ## i64
  i = 0
  while i < n
    d = source[i+c]-decoded[i+target]
    sum += d*d
    i += 4
  sum

-> sample_tga
  # One 5 x 3 BGRA row pattern, including partial alpha.
  b = u8[78]
  b[2] = 2
  b[12] = 5
  b[14] = 3
  b[16] = 32
  b[17] = 40
  15.times ->(i)
    b[18+i*4] = 240
    b[19+i*4] = 45
    b[20+i*4] = 140
    b[21+i*4] = i%5*60
  b

-> author(root)
  dir = root + "/source"
  dest = root + "/result"
  File.mkdir_p(dir)
  File.write_bytes(dir+"/tile_BaseColor.tga",sample_tga())
  File.write_bytes(dir+"/tile_NormalDX.tga",sample_tga())
  File.write_bytes(dir+"/tile_ORM.tga",sample_tga())
  File.write_bytes(dir+"/tile_Metallic.tga",sample_tga())
  File.write_bytes(dir+"/tile_Emission.tga",sample_tga())
  maker = Tureal:MaterialCook.new
  maker.build(dir,dest)
  paths = Tureal:MaterialSet.new(File.children(dest)).paths
  inputs = [140,140,140,45,140,140]
  paths.each_with_index ->(name,i)
    data = File.read_bytes(dest+"/"+name)
    t = Tureal:TextureLayout.recognize(data)
    raise "output" if t.format != [3,4,5,4,4,3][i] || t.levels.size != 3
    rgba = dds_decode(data).rgba
    raise "packed plane [name]" if (rgba[0]-inputs[i]).abs > 4
    raise "DX inversion" if i == 2 && rgba[1] != 210
    if i == 0 || i == 5
      15.times ->(j)
        raise "alpha ramp" if (rgba[j*4+3]-j%5*60).abs > 14
  File.write(dir+"/tile_NormalDX.tga","broken")
  failed = false
  begin
    maker.build(dir,root+"/failed")
  rescue error
    failed = true
  raise "partial output" if !failed || File.children(root).sort != ["result","source"]
  failed = false
  begin
    maker.build(dir,dest)
  rescue error
    failed = true
  raise "overwrote directory" if !failed || File.children(dest).size != 6
  << "PASS BC3 edge blocks, DirectX normals, packed planes, override, emission and failed cook"

-> terrain(source,dest)
  cooked = Tureal:MaterialSet.new(File.children(dest))
  original = Tureal:MaterialSet.new(File.children(source))
  raise "missing attribution" if File.read(source+"/CREDITS.txt") != File.read(dest+"/CREDITS.txt")
  original.sources.each ->(file)
    src = tureal_decode_bytes(File.read_bytes(source+"/"+file),original.mask(file) == 1)
    original.paths.each_with_index ->(path,i)
      if file == path
        name = cooked.paths[i]
        bytes = File.read_bytes(dest+"/"+name)
        t = Tureal:TextureLayout.recognize(bytes)
        raise "dimensions" if t.width != 1024 || t.height != 1024 || t.levels.size != 11
        raise "encoding" if [1,4,5,4,4][i] != t.format
        dst = dds_decode(bytes).rgba
        planes = [[0,1,2],[2],[0,1],[1],[0]][i]
        errors = []
        planes.each_with_index ->(plane,j)
          loss = channel_loss(src.rgba,dst,plane,j,src.rgba.size)
          rms = Math.sqrt(loss*~4.0 / src.rgba.size)
          errors.push((rms*100).round / ~100.0)
          raise "RMS [rms] on [name]" if rms > ~12.0
        << "PASS [name] base level RMS [errors]"

-> editor(source,dest,root)
  app = Tidelight:App.new("assets",root+"/artist",true)
  app.act("edit")
  app.drop(source)
  view = app.inspector
  view.cycle_repeat
  view.textures.select(2)
  view.scene.channel_view = 3
  app.frame(root+"/source.png")
  raise "missing export action" if !view.cookable
  app.inspection("cook")
  folder = view.path
  raise "export" if folder == source || view.cookable || app.session.level.ground != nil
  raise "lost controls" if view.repeat != 2 || view.scene.channel_view != 3 || view.textures.mip != 2
  app.frame(root+"/normals.png")
  File.children(dest).each ->(name)
    raise "different output" if File.binread(dest+"/"+name) != File.binread(folder+"/"+name)
  view.compare_export
  raise "source" if view.path != source || view.textures.mip != 2
  view.compare_export
  raise "cooked" if view.path != folder || view.repeat != 2
  view.scene.channel_view = 0
  view.textures.select(-1)
  app.frame(root+"/editor.png")
  app.inspection("apply")
  style = app.session.level.ground
  raise "ground" if style == nil || style.tile != 50
  app.act("undo")
  raise "undo" if app.session.level.ground != nil
  app.act("redo")
  raise "redo" if app.session.level.ground.signature != style.signature
  app.act("export")
  chart = app.session.last_export + "/chart.isle"
  receiver = Tidelight:App.new("assets",root+"/player",true)
  receiver.act("edit")
  receiver.drop(chart)
  receiver.act("test")
  raise "portable material" if receiver.session.mode != "test" || receiver.session.level.ground.signature != style.signature || receiver.scenery.surfaces.missing != 0
  receiver.frame(root+"/playtest.png")
  << "Cooked export [chart]"
  << "PASS editor source comparison, identical DDS files, apply, undo, redo, chart transfer and playtest"

-> gpu(source,dest,root)
  raise "window" if !ccall("w_tu_open","Cooking",1280,800,true)
  begin
    inspector = Tureal:Inspector.new(Tureal:Hud.new,"assets",source)
    original = inspector.textures.bytes
    inspector.frame(root+"/before.png")
    inspector.open(dest)
    inspector.frame(root+"/after.png")
    cooked = inspector.textures.bytes
    if (inspector.scene.upload.capabilities & 50) == 50
      raise "blocks" if cooked != 4194384 || cooked*3 > original
    inspector.compare_storage
    raise "decode" if inspector.scene.upload.compressed
    inspector.frame(root+"/decoded.png")
    << "PASS GPU texture storage [original] to [cooked] bytes"
    inspector.close
    editor(source,dest,root)
  ensure
    ccall("w_tu_close")

root = "build/cooking-" + Random.uuid.to_s
source = "assets/materials/rocky_terrain_02"
dest = root + "/terrain"
author(root)
Tureal:MaterialCook.new.build(source,dest)
terrain(source,dest)
gpu(source,dest,root)
<< "Preview [root]"
