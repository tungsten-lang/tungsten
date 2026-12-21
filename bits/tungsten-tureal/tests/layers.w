use ../lib/tureal

-> capture(scene,name)
  file = "build/coverage-" + name + ".png"
  ccall("w_tu_begin",0x000000ff)
  scene.render(~0.0,0,0,~10.0)
  ok = ccall("w_tu_capture",file)
  ccall("w_tu_end")
  raise "capture" if !ok
  File.binread(file)

-> center(scene,name,expected)
  image = png_decode(capture(scene,name))
  offset = (image.width*(image.height/2)+image.width/2)*4
  3.times ->(i)
    sample = image.rgba[offset+i]
    raise "[name] channel [i] got [sample] expected [expected[i]]" if (sample-expected[i]).abs > 2

raise "context" if !ccall("w_tu_open","Coverage checks",640,480,true)
begin
  s = Tureal:Scene.new(640,480,"assets/shaders")
  s.camera.reset(0,0,~4.0)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~0.0001)
  s.channel_view = 1
  folder = "build/glass-" + Random.uuid.to_s
  File.mkdir_p(folder)
  pane = File.read("tests/pane.gltf")
  blue = pane.replace("1,0,0,0.5","0,0,1,0.5")
  File.write(folder + "/blue.gltf",blue)
  red = s.model(0,"tests/pane.gltf")
  red.z = ~0.5
  glass = s.model(1,folder + "/blue.gltf")
  # Submitted in the wrong order for the front view.
  center(s,"near-red",[128,0,64])
  red.opacity = ~0.5
  center(s,"thin-red",[64,0,96])
  red.opacity = ~1.0
  raise "caster leak" if s.casters != 0 || s.transparent != 2
  s.camera.turn(~3.14159265359)
  center(s,"near-blue",[64,0,128])
  glass.visible = false
  s.channel_view = 3
  center(s,"reverse-normal",[64,64,0])
  # The high bits select a lamp in shaft.fs, including on a two-sided mesh.
  s.fragment_source(3,"#version 330\nuniform int mapFlags; uniform bool turealDoubleSided; out vec4 color; void main(){ color=vec4(float(mapFlags>>14)/16.,turealDoubleSided?1.:0.,0.,1.); }")
  red.shader = 3
  center(s,"no-beam",[0,255,0])
  red.light_index = 11
  center(s,"last-beam",[191,255,0])
  red.light_index = -1
  red.shader = 1
  red.coverage("opaque")
  center(s,"culled",[0,0,0])
  s.camera.turn(-~3.14159265359)
  center(s,"normal",[128,128,255])
  s.channel_view = 1
  red.coverage("mask",~0.5)
  center(s,"equal-cutoff",[255,0,0])
  red.coverage("mask",~0.5001)
  center(s,"above-cutoff",[0,0,0])
  red.coverage("auto")
  # Transparent instances above and below the red panel have to interleave.
  g = s.batch(1,true)
  g.instance(0,0,1)
  g.instance(0,0,-1)
  center(s,"instances",[64,0,159])
  raise "queue size" if s.transparent != 3
  red.coverage("opaque")
  center(s,"occlusion",[128,0,128])
  raise "depth pass" if s.casters != 2 || s.transparent != 2
  g.coverage("add",~0.5,true)
  center(s,"additive",[255,0,128])
  s.remove_group(g.group)
  center(s,"retired",[255,0,0])
  raise "depth restore" if s.transparent != 0 || s.calls != 1
  << "PASS sorted alpha across instances, orbit, backfaces, depth, masks, additive light and retirement"

  # Override the images of a valid model to exercise channel controls.
  doc = JSON.parse(pane)
  doc["materials"] = [{"normalTexture": {"index": 0, "scale": 0}, "occlusionTexture": {"index": 1, "strength": ~0.5}}]
  doc["images"] = [{"uri": "normal.png"},{"uri": "ao.png"}]
  doc["textures"] = [{"source": 0},{"source": 1}]
  Raster.new(8,8,0xea80be).write_png(folder + "/normal.png")
  Raster.new(8,8,0x404040).write_png(folder + "/ao.png")
  path = folder + "/maps.gltf"
  File.write(path,JSON.encode(doc))
  s.load_model(0,path)
  red.coverage("auto")
  s.channel_view = 5
  center(s,"occlusion-strength",[160,160,160])
  s.channel_view = 3
  center(s,"zero-scale",[128,128,255])
  doc["materials"][0]["normalTexture"]["scale"] = 1
  File.write(path,JSON.encode(doc))
  s.load_model(0,path)
  center(s,"normal-scale",[237,127,192])
  before = capture(s,"intact")
  File.write(folder + "/ao.png","not an image")
  rejected = false
  begin
    s.load_model(0,path)
  rescue error
    rejected = true
  raise "partial model commit" if !rejected || capture(s,"preserved") != before
  << "PASS normal scale, occlusion strength, atomic failed model replacement"
  s.close

  # The caster is one unit in front of the receiver. Sample to the left
  # of the visible pane, where the oblique sun projects its shadow.
  shadow = Tureal:Scene.new(640,480,"assets/shaders")
  shadow.camera.reset(0,0,~4.0)
  shadow.camera.turn(-shadow.camera.yaw)
  shadow.camera.tilt(~0.0001)
  shadow.sun = [~0.85,~0.10,~1.0]
  shadow.mesh.quad([-2,-2,0],[2,-2,0],[2,2,0],[-2,2,0],0x808080ff)
  shadow.mesh.upload(0)
  shadow.add(0)
  caster = shadow.model(0,"tests/pane.gltf")
  caster.z = ~1.0
  sample = 4*(240*640+146)
  clean = png_decode(capture(shadow,"blend-shadow")).rgba[sample]
  caster.coverage("mask",~0.5)
  dark = png_decode(capture(shadow,"solid-shadow")).rgba[sample]
  caster.coverage("mask",~0.51)
  cut = png_decode(capture(shadow,"cut-shadow")).rgba[sample]
  raise "shadow mismatch [clean] [dark] [cut]" if cut != clean || clean-dark < 40
  << "PASS alpha-tested shadow, red channel [clean] lit and [dark] shaded"
  shadow.close
ensure
  ccall("w_tu_close")
