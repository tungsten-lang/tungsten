use ../lib/tureal
GC.enable

-> render(film,lens,label)
  frame = u8[480*320*4]
  ccall("w_tu_begin",0x000000ff)
  film.render(~0.0,lens,0,0,~24.0)
  raise "Readback" if !ccall("w_tu_read_rgba",frame)
  raise "Capture" if !ccall("w_tu_capture","build/transport-"+label+".png")
  ccall("w_tu_end")
  frame

-> delta(a,b) (u8[] u8[]) i64
  sum = 0 ## i64
  i = 0 ## i64
  while i < a.size
    sum += (a[i]-b[i]).abs
    i += 1
  sum

-> quad(scene,slot,x1,x2,y,z,color)
  mesh = scene.mesh
  mesh.quad([x1,-y,z],[x2,-y,z],[x2,y,z],[x1,y,z],color)
  mesh.upload(slot)
  scene.add(slot)

raise "Window" if !ccall("w_tu_open","Optics",480,320,true)
begin
  scene = Tureal:Scene.new(480,320,"assets/shaders")
  scene.shadow_quality(512)
  scene.sea_level = -20
  film = scene.film("assets/shaders")
  film.shadows = false
  film.shafts = false
  film.bloom = false
  film.antialias(false)
  lens = Tureal:Lens.new(0,0,5,0,0,0,50)
  wall = quad(scene,0,-6,6,4,-2,0x212332ff)
  sheets = []
  12.times ->(i)
    node = quad(scene,i+1,-2,2,1,0,i%2 == 0 ? 0xff6218ff : 0x267bffff)
    node.coverage("blend",~0.5,true)
    node.opacity = ~0.12
    node.yaw = (i-6)*~0.095
    sheets.push(node)
  scene.weighted_transparency
  deep = render(film,lens,"deep")
  raise "No accumulation" if scene.peel_pixels <= 0 || scene.peel_pixels > 480*320
  12.times ->(i) scene.nodes[i+1] = sheets[11-i]
  error = delta(deep,render(film,lens,"reverse"))
  << "12 intersecting sheets, reversed order delta [error]"
  raise "Submission order" if error > 40
  # Every sheet also participates in the RGB attenuation, including
  # coincident surfaces where a depth peel would break the tie.
  sheets.each_with_index ->(sheet,i)
    sheet.glass(i%2 == 0 ? ~0.01 : ~1.0,~0.42,~0.76,~1.42,~0.16)
    sheet.yaw = ~0.0 if i == 2 || i == 8
  tint = render(film,lens,"tint")
  12.times ->(i) scene.nodes[i+1] = sheets[i]
  spectral = delta(tint,render(film,lens,"tint-reverse"))
  << "12 colored refractors, reversed order delta [spectral]"
  raise "Spectral order" if spectral > 80 || delta(tint,deep) < 10000
  sheets.each_with_index ->(sheet,i)
    sheet.clear_glass
    sheet.yaw = (i-6)*~0.095
    sheet.visible = i < 8
  partial = delta(deep,render(film,lens,"eight"))
  << "Layers beyond eight changed [partial]"
  raise "Lost tail" if partial < 20000
  sheets.each ->(sheet) sheet.visible = false
  pane = sheets[0]
  pane.visible = true
  pane.place(~3.0,0,0)
  pane.yaw = -~1.26
  pane.opacity = ~0.06
  pane.glass(1,1,1,~1.56,~2.4)
  wall.visible = false
  source = quad(scene,13,~5.05,12,6,-2,0xff482aff)
  screen = render(film,lens,"screen")
  source.visible = false
  raise "Source visible in primary" if delta(screen,render(film,lens,"missing")) != 0
  scene.reflection.room([0,0,0],[-12,-6,-2,12,6,6],128)
  scene.offscreen_refraction = true
  empty = render(film,lens,"empty")
  source.visible = true
  outside = render(film,lens,"outside")
  difference = delta(empty,outside)
  << "Off-camera source changed [difference] levels"
  raise "No transmission from cube" if difference < 5000
  scene.weighted_transparency(false)
  exact = render(film,lens,"peeled")
  raise "Single layer disagreement [delta(outside,exact)]" if delta(outside,exact) > 3000
  scene.reflection.cached = true
  render(film,lens,"retained")
  raise "Probe reuse" if scene.reflection.faces != 0
  scene.offscreen_refraction = false
  render(film,lens,"change-mode")
  raise "Stale probe contents" if scene.reflection.faces != 6
  scene.offscreen_refraction = true
  raise "Stale lens in probe" if delta(exact,render(film,lens,"reprobe")) != 0 || scene.reflection.faces != 6
  source.visible = false
  scene.reflection.enabled = false
  scene.offscreen_refraction = false
  wall.visible = true
  pane.place(0,0,0)
  pane.yaw = ~0.0
  << "PASS weighted order, deep overlap, offscreen radiance and peel match"
  pane.glass(~0.0001,~0.65,1,~1.55,~0.25)
  pane.opacity = ~0.28
  spot = Tureal:Light.new(16,[48,48,48],11,16).place(0,0,6).aim(0,0,-1)
  dark = render(film,lens,"unlit")
  scene.caustics(spot,[pane],8,128)
  scene.cache_caustics = true
  lit = render(film,lens,"focus")
  count = scene.focus_updates
  raise "Focus reuse" if delta(lit,render(film,lens,"held")) != 0 || scene.focus_updates != count
  spot.color[2] = 0
  raise "Light change" if delta(lit,render(film,lens,"color")) == 0 || scene.focus_updates != count+1
  spot.color[2] = 48
  << "Caustic energy [delta(lit,dark)]"
  raise "No lamp focus" if delta(lit,dark) < 20000
  center = (160*480+240)*4
  raise "Missing blue transmission" if lit[center+2]-dark[center+2] <= lit[center]-dark[center]
  pane.yaw = ~0.45
  raise "Stale focus" if delta(lit,render(film,lens,"tilt")) < 15000
  pane.yaw = ~0.0
  # Block the lamp behind the camera. Nothing else in the image changes.
  blocker = quad(scene,14,-4,4,4,~5.4,0xffffffff)
  scene.caustics(spot,[pane,blocker],8,128)
  raise "Opaque blocker" if delta(dark,render(film,lens,"blocked")) != 0
  blocker.visible = false
  raise "Stale blocker" if delta(lit,render(film,lens,"restored")) != 0
  scene.caustics(spot,[pane],10,128)
  raise "Wrong receiver" if delta(dark,render(film,lens,"wrong")) != 0
  scene.caustics(nil)
  raise "Removed beam" if delta(dark,render(film,lens,"disabled")) != 0
  << "PASS RGB caustic, moving lens, off-camera occluder, receiver rejection and removal"
  # Two facets flank a gap. With straight rays the gap cannot be lit
  # from either facet. Tilting them toward one another must fill it.
  pane.visible = false
  blank = render(film,lens,"blank")
  pair = [-1,1].map ->(side)
    facet = quad(scene,side == -1 ? 15 : 16,-~0.49,~0.49,1,0,0xffffffff)
    facet.place(side*~0.85,0,0)
    facet.coverage("blend",~0.5,true)
    facet.opacity = ~0.12
    facet.glass(1,1,1,~1.55,~0.14)
    facet
  scene.receiver_only = true
  scene.caustics(spot,pair,8,256)
  flat = render(film,lens,"flat")
  raise "Lit straight through a gap" if flat[center] != blank[center]
  pair[0].yaw = -~0.8
  pair[1].yaw = ~0.8
  focused = render(film,lens,"converge")
  << "Gap brightness [flat[center]] to [focused[center]]"
  raise "Facets failed to focus" if focused[center]-flat[center] < 20
  pair[1].visible = false
  single = render(film,lens,"one-facet")
  raise "Missing additive focus" if single[center] <= flat[center] || single[center] >= focused[center]
  pair[0].visible = false
  raise "Stale focus after hiding lenses" if delta(blank,render(film,lens,"no-facets")) != 0
  << "PASS displacement through a gap and two overlapping caustics"
  # Independent maps overlap the same surface. A change to one source
  # must not redraw the others, nor can it leave a stale energy texture.
  pair.each ->(facet) facet.visible = true
  red = Tureal:Light.new(16,[20,0,0],11,16).place(0,0,6).aim(0,0,-1)
  blue = Tureal:Light.new(16,[0,0,20],11,16).place(0,0,6).aim(0,0,-1)
  scene.caustics(red,pair,8,128)
  warm = render(film,lens,"red")
  count = scene.focus_updates
  scene.add_caustic(blue,pair,8,256)
  both = render(film,lens,"dual")
  raise "Rebuilt red light" if scene.focus_updates != count+1
  raise "No blue light" if both[center+2] <= warm[center+2]+10 || both[center] != warm[center]
  blue.color[2] = 0
  raise "Independent invalidation" if delta(warm,render(film,lens,"blue-off")) != 0 || scene.focus_updates != count+2
  blue.color[2] = 20
  scene.add_caustic(spot,pair,10,64)
  scene.add_caustic(red,pair,8,64)
  four = render(film,lens,"four")
  raise "Missing fourth light" if four[center] <= both[center] || scene.focus_updates != count+5
  raise "All lights stationary" if delta(four,render(film,lens,"four-again")) != 0 || scene.focus_updates != count+5
  scene.caustics(blue,pair,8,256)
  scene.add_caustic(red,pair,8,128)
  raise "Light order" if delta(both,render(film,lens,"dual-reverse")) > 30
  scene.caustics(red,pair,8,128)
  raise "Stale light on shrink" if delta(warm,render(film,lens,"single")) != 0
  << "PASS four projectors, overlapping colors, light order, independent refresh and removal"
  scene.close
ensure
  ccall("w_tu_close")
