# Hide the two casters only after recording depth. Count partial coverage
# on an unobstructed, flat white receiver, independent of material shading.
use ../lib/tureal
GC.enable

-> partial(pixels,n) (u8[] i64) i64
  i = 0
  count = 0
  while i < n
    v = pixels[i]
    count += 1 if v > 12 && v < 243
    i += 4
  count

-> capture(scene,node,height,radius,name)
  node.visible = true
  node.y = height
  scene.sun_radius = radius
  pixels = ByteArray.new(960*640*4)
  ccall("w_tu_begin",0xffffffff)
  scene.depth(0,0,~10.0,false,true,~1.35)
  node.visible = false
  scene.view(~1.35,scene.camera)
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  raise "Capture" if !ccall("w_tu_capture","build/sun-[name].png")
  ccall("w_tu_end")
  pixels

-> pair(scene,node,height,radius,name,expected)
  atlas = scene.local_shadows
  atlas.indexed = false
  atlas.range_culling = false
  scene.solid_sun = false
  base = capture(scene,node,height,radius,name+"-base")
  raise "Unexpected indexing" if scene.shared_corners != 0 || scene.solid_calls != 0
  reference = atlas.snapshot
  atlas.indexed = true
  atlas.range_culling = true
  scene.solid_sun = true
  optimized = capture(scene,node,height,radius,name)
  raise "Different pixels [name]" if optimized != base
  raise "Unexpected path [name]" if scene.solid_calls != expected || (scene.shared_corners > 0) != (expected > 0)
  raise "Different lamp atlas [name]" if reference == nil || atlas.snapshot != reference
  raise "Unexpected lamp path [name]" if (atlas.indexed_calls > 0) != (expected > 0)
  n = partial(base,base.size)
  << "[name] [n] partial pixels, [scene.shared_corners] reused corners"
  n

-> boxes(mesh,alpha)
  [-1,1].each ->(x)
    mesh.block(x,0,0,~1.2,~0.1,~1.4,0xffffff00+alpha)
    mesh.segment_bounds(true)
  mesh.upload(2,false,0,true)

raise "Window" if !ccall("w_tu_open","Sun shadows",960,640,true)
begin
  scene = Tureal:Scene.new(960,640,"assets/shaders")
  scene.cell_culling = true
  scene.local_shadows.resolution(128)
  scene.stationary([Tureal:Light.new(7,[1,1,1]).place(0,4,0).emitter(~0.1)])
  scene.channel_view = 8
  scene.camera.reset(0,0,~5.0)
  scene.camera.tilt(~1.28)
  scene.sun = [-~0.45,~1.0,~0.12]
  m = scene.mesh
  m.block(0,-1,0,20,1,20,0xffffffff)
  m.upload(1)
  floor = scene.add(1)
  floor.casts = false
  boxes(m,255)
  node = scene.add(2)
  raise "Index size" if m.sun_index_bytes(2) != 144
  sharp = pair(scene,node,~2.5,~0.0,"sharp",1)
  low = pair(scene,node,~0.1,~0.065,"contact",1)
  high = pair(scene,node,~2.5,~0.065,"raised",1)
  raise "Penumbra did not widen" if low < 100 || high < low*3 || high < sharp*3
  boxes(m,251)
  node.vertex_tags = true
  pair(scene,node,~1.7,~0.065,"wind",1)
  node.vertex_tags = false
  node.coverage("mask",~0.99)
  raise "Vertex cutout" if pair(scene,node,~1.7,~0.065,"mask",0) != 0
  node.coverage("mask",~0.2)
  node.texture = 11
  scene.pixels(11,1,1,ByteArray.new(4))
  raise "Texture cutout" if pair(scene,node,~1.7,~0.065,"transparent",0) != 0
  node.strength = ~0.3
  pair(scene,node,~1.7,~0.065,"mixed",1)
  node.coverage("opaque",~0.5,true)
  pair(scene,node,~1.7,~0.065,"two-sided",0)
  node.coverage("opaque")
  m.retain_segment(2,0)
  m.block(1,0,0,~0.3,~0.7,~1.4,0xffffffff)
  m.segment_bounds()
  m.upload(2,false,0,true)
  raise "Stale indices" if m.sun_index_bytes(2) != 0
  pair(scene,node,~1.7,~0.065,"patch",0)
  boxes(m,255)
  scene.local_shadows.cached = true
  capture(scene,node,~1.7,~0.065,"warm-up")
  capture(scene,node,~1.7,~0.065,"warm")
  raise "Expected cached lamp" if scene.local_shadows.faces != 0
  scene.fragment_source(0,File.read("assets/shaders/shadow.fs"))
  capture(scene,node,~1.7,~0.065,"replaced")
  raise "Stale depth shader" if scene.local_shadows.faces != 6 || scene.local_shadows.indexed_calls != 0
  scene.local_shadows.cached = false
  pair(scene,node,~1.7,~0.065,"custom",0)
  # The receiver displays sun visibility. Count the integral of the
  # shadow independently of tone mapping or the transparent surface.
  node.texture = -1
  node.coverage("blend")
  node.transmission = true
  node.opacity = ~0.0
  clear = capture(scene,node,~1.7,~0.0,"clear")
  node.opacity = ~1.0
  full = capture(scene,node,~1.7,~0.0,"dense")
  node.opacity = ~0.5
  half = capture(scene,node,~1.7,~0.0,"thin")
  blocked = 0
  absorbed = 0
  (960*640).times ->(i)
    blocked += clear[4*i]-full[4*i]
    absorbed += clear[4*i]-half[4*i]
  ratio = absorbed.to_f / [1,blocked].max
  raise "Sun fraction [ratio]" if blocked < 10000 || (ratio-~0.5).abs > ~0.035
  scene.sun_revision = 42
  capture(scene,node,~1.7,~0.0,"prime")
  previous = node.bounds
  node.x = ~1.5
  node.opacity = ~0.25
  scene.invalidate_casters([previous],[node.bounds])
  patch = capture(scene,node,~1.7,~0.0,"cropped")
  depth = scene.sun_snapshot
  pixels = scene.sun_pixels
  raise "Sun region [pixels]" if pixels <= 0 || pixels >= scene.shadow_size*scene.shadow_size
  scene.invalidate_geometry
  refreshed = capture(scene,node,~1.7,~0.0,"uncropped")
  raise "Scissor left stale shadows" if patch != refreshed || scene.sun_pixels != scene.shadow_size*scene.shadow_size
  raise "Stale sun texels" if depth == nil || depth != scene.sun_snapshot
  << "PASS sun absorption [ratio], [pixels] shadow pixels, exact full refresh"
  node.x = 0
  node.opacity = ~0.5
  node.glass(~1.0,~0.25,~0.01)
  tint = capture(scene,node,~1.7,~0.0,"filtered")
  loss = [0,1,2].map ->(band)
    total = 0
    (960*640).times ->(i) total += clear[4*i+band]-tint[4*i+band]
    total.to_f / blocked
  << "Filtered sun absorption [loss]"
  [~0.50,~0.75,~0.95].each_with_index ->(expect,k)
    raise "Tinted shadow [k]" if (loss[k]-expect).abs > ~0.035
  lamps = scene.local_shadows.snapshot
  red = 0
  blue = 0
  (lamps.size / 4).times ->(i)
    red += 1 if lamps[4*i] < 250
    blue += 1 if lamps[4*i+2] < 250
  raise "Lamp RGB depth [red] [blue]" if red < 20 || blue < red*~1.6
  node.clear_glass
  raise "Stale RGB shadow" if capture(scene,node,~1.7,~0.0,"gray") != half
  << "PASS colored sun and local depth, [red] red vs [blue] blue lamp samples and scalar restoration"
  scene.close
  << "PASS sun and lamp shadow contact, height, alpha, deformation tags, patching and shader replacement"
ensure
  ccall("w_tu_close")
