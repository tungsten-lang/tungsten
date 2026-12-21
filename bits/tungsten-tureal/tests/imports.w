# External models are test inputs only. See tests/fetch-imports.
use ../game/app

GC.enable

-> render(scene, name)
  path = "build/imports/[name].png"
  ccall("w_tu_begin",0x17252fff)
  scene.render(~0.5,0,0,~12.0)
  ok = ccall("w_tu_capture",path)
  ccall("w_tu_end")
  raise "capture [name]" if !ok
  File.binread(path)

-> pixel(bitmap, x, y, channel = 0)
  i = x * bitmap.width / 1280
  j = y * bitmap.height / 720
  bitmap.rgba[4*(j*bitmap.width+i)+channel]

# Compare interior samples of a mapped hemisphere with the neighboring
# geometric hemisphere. Ignore the silhouette, text and horizon boundary.
-> paired(image, left, right, y)
  [-8,8].each ->(dy)
    [-6,6].each ->(dx)
      3.times ->(c)
        delta = pixel(image,left+dx,y+dy,c) - pixel(image,right+dx,y+dy,c)
        raise "tangent mismatch [left] [right] at [y] by [delta]" if delta.abs > 38

-> tangents(name, bytes)
  image = png_decode(bytes)
  5.times ->(i)
    y = 216 + i * 72
    if name == "NormalTangentTest"
      [467,611,755].each ->(x) paired(image,x,x+58,y)
    else
      [410,694].each ->(x)
        [58,116,174].each ->(offset) paired(image,x,x+offset,y)

-> swatch(folder, name, rgb)
  File.mkdir_p(folder)
  Raster.new(8,8,rgb).write_png(folder + "/" + name + ".png")

# The five panels sit on a marble backing. Its chroma is much lower than
# that of the cyan and yellow stripes. Sample between the cutoff marks.
-> contrast(image,x,y)
  sum = 0
  80.times ->(k)
    r = pixel(image,x-40+k,y)
    b = pixel(image,x-40+k,y,2)
    sum += (r-b).abs
  sum / 80

-> alpha_panels(s)
  node = s.model(0,"build/imports/AlphaBlendModeTest.glb")
  node.y = -~1.035
  s.camera.reset(0,0,~5.4)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~0.0001)
  s.channel_view = 1
  frame = render(s,"AlphaBlendModeTest")
  image = png_decode(frame)
  raise "transparent passes" if s.transparent != 2 || s.casters != 57 || s.submitted != 65
  last = -1
  4.times ->(i)
    y = 270+i*60
    solid = contrast(image,240,y)
    ramp = contrast(image,440,y)
    raise "opaque [solid]" if solid < 110
    raise "blend ramp [i] [ramp]" if ramp < last+10 || (ramp-solid*(2*i+1)/8).abs > 44
    last = ramp
    3.times ->(j)
      value = contrast(image,640+j*200,y)
      raise "cutoff [i] [j] [value]" if i > j ? value < 110 : value > 60
  # This model embeds JPEG maps, unsupported by some raylib builds.
  raise "missing backing texture" if pixel(image,1030,262)-pixel(image,1030,262,2) < 6
  s.channel_view = 0
  render(s,"AlphaLit")
  node.visible = false
  << "PASS Khronos AlphaBlendModeTest, opaque coverage, blend ramp, three cutoffs and embedded JPEG"

-> factors(s)
  node = s.model(0,"tests/factors.gltf")
  s.camera.reset(0,0,~4.0)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~0.0001)
  # Left has explicit factors, middle is zero, right uses glTF defaults.
  [[2,179,255],[4,77,255],[6,188,0]].each ->(row)
    s.channel_view = row[0]
    probe = png_decode(render(s,"factors-[row[0]]"))
    raise "scalar [row[0]]" if (pixel(probe,280,360)-row[1]).abs > 1
    raise "zero [row[0]]" if pixel(probe,640,360) != 0
    raise "default [row[0]]" if pixel(probe,1000,360) != row[2]
    if row[0] == 6
      raise "emissive color" if pixel(probe,280,360,1) != 0 || (pixel(probe,280,360,2)-137).abs > 1
  node.visible = false
  s.channel_view = 0
  << "PASS glTF scalar metalness, roughness, emission and unassigned primitives"

-> material_tests(s)
  root = "build/imports/" + Random.uuid.to_s
  packed = root + "/packed"
  split = root + "/split"
  broken = root + "/broken"
  plain = root + "/plain"
  swatch(packed,"ARM",0x9b38d2)
  swatch(packed,"NormalDX",0x8040ee)
  swatch(split,"AO",0x9b9b9b)
  swatch(split,"Roughness",0x383838)
  swatch(split,"Metallic",0xd2d2d2)
  swatch(split,"NormalGL",0x80bfee)
  swatch(broken,"Color",0xff0033)
  File.write(broken + "/roughness.png","invalid")
  swatch(plain,"Color",0x368c92)
  s.mesh.block(0,-1,0,2,2,2,0xffffffff)
  s.mesh.upload(0)
  node = s.add(0)
  node.texture = s.material(1,packed)
  a = render(s,"packed")
  # These are data values. A gamma conversion or channel swap is visible
  # even if the packed and split implementations share the same error.
  [[2,210],[4,56],[5,155]].each ->(pair)
    s.channel_view = pair[0]
    probe = png_decode(render(s,"channel-[pair[0]]"))
    raise "wrong scalar [pair[0]]" if (pixel(probe,640,360)-pair[1]).abs > 1
  s.channel_view = 0
  s.material(1,split)
  raise "packed / separate mismatch" if render(s,"separate") != a
  failed = false
  begin
    s.material(1,broken)
  rescue error
    failed = true
  raise "partial commit" if !failed || render(s,"rollback") != a
  raise "colour policy leaked" if !IMG_COLOUR[0]
  s.material(1,plain)
  b = render(s,"plain")
  s.channel_view = 1
  base = png_decode(render(s,"albedo"))
  [54,140,146].each_with_index ->(value,c)
    raise "sRGB roundtrip" if (pixel(base,640,360,c)-value).abs > 1
  s.channel_view = 0
  raise "unchanged material" if b == a
  s.texture(2,plain + "/Color.png")
  node.texture = 2
  raise "retained maps" if render(s,"clean") != b
  s.texture(2,plain + "/Color.png",5)
  raise "no emission" if render(s,"emissive") == b
  << "PASS packed ORM, DirectX normal conversion, atomic reload, stale maps, emission"
  node.texture = s.material(1,"assets/materials/rocky_terrain_02")
  rock = render(s,"rock")
  node.strength = ~0.0
  raise "flat terrain" if rock == render(s,"flat")
  node.strength = ~1.0
  previous = rock
  lossless = ""
  # The three lossless fixtures encode the same pixels. Alternate them
  # with distinct sources so missing uploads cannot pass by accident.
  ["tiny.bmp","bc1.dds","tiny.tga","bc1.ktx2","lossless.webp","lossy.webp"].each ->(name)
    s.texture(3,"../../spec/fixtures/codec/" + name)
    node.texture = 3
    output = render(s,name)
    raise "missing texture [name]" if output == rock || output == previous
    lossless = output if name == "tiny.bmp"
    if name == "tiny.tga" || name == "lossless.webp"
      raise "lossless mismatch [name]" if output != lossless
    previous = output
  << "PASS Poly Haven JPEG material and DDS, KTX2, BMP, TGA, WebP texture uploads"
  s.fragment(4,"tests/parameters.fs")
  node.shader = 4
  raise "inactive parameter" if s.uniform(4,"absent",[~1.0])
  raise "vec4" if !s.uniform(4,"surface",[~0.5,~0.25,~0.75,~1.0])
  raise "vec3" if !s.uniform(4,"lightTint",[~0.5,~1.0,~0.5])
  raise "vec2" if !s.uniform(4,"shift",[~0.125,~0.25])
  raise "float" if !s.uniform(4,"gain",[~0.5])
  raise "ivec3" if !s.uniform(4,"bias",[10,7,19],true)
  raise "int" if !s.uniform(4,"mode",[2],true)
  probe = png_decode(render(s,"custom-parameters"))
  [74,103,67].each_with_index ->(expected,c)
    raise "shader component [c]" if (pixel(probe,640,360,c)-expected).abs > 1
  << "PASS custom GLSL float and integer scalar and vector uniforms"

-> animations
  preview = Tureal:Inspector.new(Tureal:Hud.new,"assets","build/imports/Fox.glb")
  begin
    raise "Missing fox clips" if !preview.running || preview.scene.rigs[0].clips.size != 3
    preview.cycle_clip(1)
    preview.seek(~0.0)
    preview.frame("build/imports/fox-play.png")
    a = render(preview.scene,"fox-start")
    preview.seek(~0.31)
    preview.frame("build/imports/fox-walk.png")
    raise "Frozen walk" if render(preview.scene,"fox-middle") == a
    preview.cycle_clip(1)
    preview.seek(~0.2)
    preview.frame("build/imports/fox-run.png")
    preview.cycle_clip(-1)
    preview.frame("build/imports/fox-return.png")
    raise "Non-repeatable seek" if render(preview.scene,"fox-reset") != a
    preview.open("build/imports/RiggedSimple.glb")
    raise "Missing rig" if !preview.running || preview.scene.rigs[0].joints.size != 2
    preview.frame("build/imports/hinge.png")
    a = render(preview.scene,"hinge-start")
    preview.seek(preview.clip.duration*~0.42)
    preview.frame("build/imports/hinge-bent.png")
    raise "Frozen hinge" if render(preview.scene,"hinge-end") == a
    preview.open("build/imports/BoxTextured.glb")
    raise "Stale animation" if preview.animated? || preview.running
  ensure
    preview.close
  << "PASS Khronos Fox and RiggedSimple, GPU deformation, clip switching, scrubbing and reload"

raise "window" if !ccall("w_tu_open","Asset checks",1280,720,true)
begin
  s = Tureal:Scene.new(1280,720,"assets/shaders")
  s.fragment(3,"build/imports/grayscale.fs")
  blank = render(s,"empty")
  models = [["NormalTangentTest",~1.0,7774],["NormalTangentMirrorTest",~1.0,5240],["BoxTextured",~1.65,12],["MetalRoughSpheres",~0.26,501776],["WaterBottle",~8.0,4510]]
  models.each_with_index ->(item,i)
    name = item[0]
    mesh = s.model(0,"build/imports/[name].glb")
    mesh.scale = item[1]
    s.camera.reset(0,0,~4.0)
    s.camera.turn(-~0.7853981634)
    s.camera.tilt(~0.0001) if i < 2
    shot = render(s,name)
    raise "missing model [name]" if s.submitted != item[2] || shot == blank
    tangents(name,shot) if i < 2
    if name == "BoxTextured"
      mesh.shader = 3
      gray = render(s,"grayscale")
      raise "shader unchanged" if gray == shot
      File.write("build/imports/broken.fs","#version 330\nthis is not valid glsl\n")
      failed = false
      begin
        s.fragment(3,"build/imports/broken.fs")
      rescue error
        failed = true
      raise "shader rollback" if !failed || render(s,"retained") != gray
      img = png_decode(gray)
      [270,320,410,450].each ->(y)
        rgb = pixel(img,640,y)
        raise "grayscale shader" if pixel(img,640,y,1) != rgb || pixel(img,640,y,2) != rgb
    mesh.visible = false
    << "PASS [name], [s.submitted] triangles"
  alpha_panels(s)
  factors(s)
  material_tests(s)
  s.close
  animations()
  preview = Tureal:Inspector.new(Tureal:Hud.new,"assets","build/imports/BoxTextured.glb")
  preview.open("build/imports/grayscale.fs")
  preview.frame("build/imports/preview.png")
  preview.try_open("build/imports/missing.glb")
  raise "lost custom fragment" if preview.effect != "build/imports/grayscale.fs"
  preview.close
  << "PASS preview with an unmodified raylib fragment"
  app = Tidelight:App.new("assets","build/imports/project-" + Random.uuid.to_s,true)
  app.act("edit")
  app.drop("build/imports/BoxTextured.glb")
  app.inspection("place")
  raise "GLB import" if app.inspector != nil || app.scenery.missing != 0
  app.place(143)
  app.place(127)
  app.act("select")
  app.frame("build/imports/placed.png")
  camera = app.camera
  4.times ->
    x = camera.project_x(8,9)
    y = camera.project_y(8,~1.16,9)
    hit = app.pick(x,y)
    raise "GLB pick [hit]" if hit != 143
    camera.turn(~1.570796326795)
  app.place(143)
  app.drop("assets/materials/rocky_terrain_02")
  app.inspector.open("build/imports/grayscale.fs")
  app.inspection("apply")
  app.act("alpha+")
  app.act("sides")
  chart = app.session.level
  raise "surface options" if !chart.encode.starts_with?("TIDELIGHT 4 ") || chart.props[143].surface.amount != 25
  raise "material assignment" if app.inspector != nil || chart.props[143].surface == nil || chart.props[127].surface != nil
  raise "material import" if chart.materials.size != 1 || app.scenery.surfaces.slots.size != 1
  app.frame("build/imports/painted.png")
  app.act("review_surface")
  app.frame("build/imports/review.png")
  app.act("down")
  raise "missing source" if app.review.offset == 0 || app.review.error != ""
  app.act("back")
  app.act("export")
  export = app.session.last_export
  raise "export" if export == nil
  << "Exported [export]/chart.isle"
  app.act("new")
  app.drop(export + "/chart.isle")
  raise "session lost approval" if !app.scenery.surfaces.enabled?(chart.props[143].surface.key)
  raise "reimport" if app.session.level.imports.size != 1 || app.scenery.missing != 0
  raise "material transfer" if app.session.level.encode != chart.encode || app.scenery.surfaces.missing != 0
  app.act("test")
  app.frame("build/imports/test-play.png")
  raise "playtest" if app.session.mode != "test"
  << "PASS placed GLB, triangle picking at four angles, material with stock GLSL, portable chart and playtest"
  app.act("edit")
  app.drop("build/imports/Fox.glb")
  app.inspector.cycle_clip(1)
  app.inspection("place")
  app.place(126)
  app.place(128)
  app.act("select")
  app.place(128)
  app.act("inspect")
  raise "edit existing clip" if !app.inspector.editing_model || app.inspector.clip_index != 1
  app.inspector.cycle_clip(1)
  app.inspector.seek(~0.31)
  app.frame("build/imports/freeze.png")
  app.inspection("place")
  level = app.session.level
  left = level.props[126]
  right = level.props[128]
  raise "animation edit" if right.hold != 310 || right.clip != 2 || left.hold != -1 || left.clip != 1
  moving = app.scenery.groups[left.batch].node
  fixed = app.scenery.groups[right.batch].node
  raise "duplicated rig" if moving.rig != fixed.rig
  at_start = moving.pose.palette
  frozen = fixed.pose.palette
  app.frame("build/imports/animated-level.png")
  raise "wrong playback" if at_start == moving.pose.palette || frozen != fixed.pose.palette
  app.act("export")
  exported = app.session.last_export
  app.act("new")
  app.drop(exported + "/chart.isle")
  raise "lost pose after import" if app.session.level.encode != level.encode || app.scenery.groups[right.batch].node.pose.palette != frozen
  << "Animated export [exported]/chart.isle"
  << "PASS one shared rig with separate looping and frozen poses through editor export and reimport"
ensure
  ccall("w_tu_close")
