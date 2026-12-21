use ../lib/tureal
GC.enable

-> photo(s,name,mirror = false)
  ccall("w_tu_begin",0x041624ff)
  if mirror
    s.depth(0,0,~12.0)
    s.view(~1.0,s.camera.reflected(0),true)
  else
    s.render(~1.0,0,0,~12.0)
  path = "build/shadows-"+name+".png"
  raise "capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  png_decode(File.binread(path)).rgba

-> red(pixels,x,y = 240)
  pixels[(640*y+x)*4]

-> receiver
  s = Tureal:Scene.new(640,480,"assets/shaders")
  s.camera.reset(0,0,~4.0)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~0.0001)
  s.night = ~1.0
  s.mesh.quad([-3,-2,0],[3,-2,0],[3,2,0],[-3,2,0],0xb5ae9aff)
  s.mesh.upload(0)
  s.add(0)
  s

raise "window" if !ccall("w_tu_open","Local shadows",640,480,true)
begin
  s = receiver()
  atlas = s.local_shadows
  lamp = Tureal:Light.new(6,[~8.0,~3.0,~0.4]).place(-1,0,2)
  s.stationary([lamp])
  s.mesh.block(0,-1,1,~0.32,2,~0.14,0x566877ff)
  s.mesh.upload(1)
  wall = s.add(1)
  bypass = photo(s,"bypass")
  atlas.resolution(128)
  shade = photo(s,"blocked")
  lit = red(bypass,440)
  dark = red(shade,440)
  << "Receiver [lit] to [dark], exposed [red(bypass,196)] to [red(shade,196)]"
  raise "wall missed" if lit-dark < 55 || (red(bypass,196)-red(shade,196)).abs > 2
  raise "reflected view" if red(photo(s,"mirror",true),440) != dark
  raise "candidates" if atlas.rendered != 1 || atlas.calls == 0 || atlas.triangles == 0
  # The hard shadow crosses the X/Z diagonal exactly at x=1.
  16.times ->(i) raise "seam" if red(shade,432+i) > dark+2
  wall.place(0,2,0)
  raise "moved wall" if red(photo(s,"above"),440) != lit
  wall.place(0,0,0)
  wall.coverage("blend")
  raise "blend" if red(photo(s,"blend"),440) != lit
  wall.transmission = true
  wall.opacity = ~0.0
  clear = photo(s,"clear")
  clear_map = atlas.snapshot
  wall.opacity = ~1.0
  opaque = photo(s,"opaque")
  opaque_map = atlas.snapshot
  raise "Transmission limits" if red(clear,440) != lit || red(opaque,440) != dark
  wall.opacity = ~0.5
  photo(s,"half")
  partial_map = atlas.snapshot
  raise "No fractional shadow" if partial_map == clear_map || partial_map == opaque_map
  photo(s,"repeat")
  raise "Unstable light samples" if partial_map != atlas.snapshot
  wall.transmission = false
  wall.opacity = ~1.0
  << "PASS transparent light, full opacity, half opacity and stable repeat"
  wall.coverage("mask",~1.1)
  raise "cutout" if red(photo(s,"cutout"),440) != lit
  wall.coverage("opaque")
  wall.local_caster = false
  raise "opt out" if photo(s,"optout") != bypass
  wall.local_caster = true
  s.stationary([])
  s.lights.push(lamp)
  raise "moving light" if photo(s,"moving") != shade
  atlas.cached = true
  atlas.invalidate
  raise "cache" if photo(s,"cold") != shade || atlas.rendered != 1
  raise "cache hit" if photo(s,"warm") != shade || atlas.rendered != 0
  atlas.track(0,0,1,~1.1)
  raise "tracked" if photo(s,"tracked") != shade || atlas.faces == 0
  wall.visible = false
  raise "stale shadow" if red(photo(s,"removed"),440) != lit
  wall.visible = true
  atlas.track(0,0,1,~1.1)
  raise "return" if photo(s,"back") != shade
  lamp.place(1,0,2)
  other = photo(s,"moved")
  raise "cache miss" if red(other,440) <= dark+55 || red(other,200) != dark || atlas.rendered != 1
  lamp.place(-1,0,2)
  raise "revisit" if photo(s,"revisit") != shade
  atlas.resolution(0)
  raise "release" if photo(s,"disabled") != bypass
  atlas.resolution(128)
  raise "re-enable" if photo(s,"enabled") != shade
  atlas.layered = true
  raise "static layer" if photo(s,"static") != shade
  s.invalidate_bounds(wall.bounds)
  wall.place(0,2,0)
  s.invalidate_bounds(wall.bounds)
  raise "stale base" if red(photo(s,"edit-up"),440) != lit || atlas.faces >= 6
  atlas.track(0,0,1,~1.1)
  raise "overlay copied stale base" if red(photo(s,"edit-overlay"),440) != lit
  s.invalidate_bounds(wall.bounds)
  wall.place(0,0,0)
  s.invalidate_bounds(wall.bounds)
  raise "static layer not restored" if photo(s,"edit-down") != shade
  raise "repeated static update" if photo(s,"edit-steady") != shade || atlas.faces != 0
  << "PASS edited static layer and successive moving overlays"
  wall.moving_caster = true
  atlas.invalidate
  atlas.track(0,0,1,~1.1)
  raise "overlay" if photo(s,"combined") != shade
  wall.visible = false
  raise "restore stale depth" if red(photo(s,"restored-base"),440) != lit
  raise "unnecessary static draw" if atlas.triangles != 0 || atlas.calls != 0
  wall.visible = true
  atlas.track(0,0,1,~1.1)
  raise "wrong overlay" if photo(s,"layer-return") != shade
  << "PASS restored cached distance and depth before drawing a moving caster"
  << "PASS opaque, masked, blended and moving casters, stationary and moving lamps, seams and cache"
  probe = receiver()
  probe.fragment(3,"tests/shadow_probe.fs")
  plane = probe.nodes[0]
  plane.shader = 3
  plane.casts = false
  probe.local_shadows.resolution(128)
  probe.stationary([Tureal:Light.new(8,[1,1,1]).place(0,0,-5)])
  probe.mesh.block(0,-~0.16,0,~0.32,~0.32,~0.32,0xffffffff)
  probe.mesh.upload(2)
  block = probe.add(2)
  rays = [[2,1,-1],[-2,1,-1],[1,2,1],[1,-2,1],[1,-1,2],[1,-1,-2],[2,2,2],[-2,-2,-2]]
  rays.each_with_index ->(r,i)
    probe.uniform(3,"ray",r)
    block.place(r[0]*~0.5,r[1]*~0.5,r[2]*~0.5-5)
    raise "blocked face [i]" if red(photo(probe,"face-[i]"),320) != 0
    block.place(r[0]*~1.2,r[1]*~1.2,r[2]*~1.2-5)
    raise "near face [i]" if red(photo(probe,"free-[i]"),320) != 255
  probe.close
  raise "other scene changed" if photo(s,"alone") != shade
  s.close
  << "PASS six off-axis directions, two cube corners, near and far separation and scene isolation"
  # Two nearby occluders separated by a distant part exercise disjoint
  # vertex ranges. A model transform places their local origin at the wall.
  s = receiver()
  atlas = s.local_shadows
  atlas.resolution(128)
  atlas.cached = true
  s.stationary([lamp])
  m = s.mesh
  [-~0.3,~85.0,~0.3].each ->(x)
    m.block(x,-1,0,~0.34,2,~0.16,0x875633ff)
    m.segment_bounds
  m.upload(1)
  wall = s.add(1).place(0,0,1)
  wall.yaw = ~0.19
  wall.scale = ~0.9
  wall.coverage("mask",~0.5,true)
  atlas.segment_culling = false
  reference = photo(s,"parts-full")
  total = atlas.triangles
  atlas.segment_culling = true
  atlas.invalidate
  raise "Segmented shadow mismatch" if photo(s,"parts-filtered") != reference || atlas.triangles >= total
  # The next upload has an unmarked final part. It must still render.
  m.block(65,0,0,1,1,1,0x123456ff)
  m.segment_bounds
  m.block(75,0,0,1,1,1,0x123456ff)
  m.segment_bounds
  m.block(0,-1,0,~0.32,2,~0.14,0x566877ff)
  m.upload(1)
  wall.yaw = ~0.0
  wall.scale = ~1.0
  wall.coverage("opaque")
  atlas.invalidate
  raise "Lost unmarked tail" if red(photo(s,"parts-tail"),440) != dark
  m.upload(1)
  atlas.invalidate
  raise "Stale segments after unload" if red(photo(s,"parts-empty"),440) != lit
  m.block(0,0,0,1,1,1,0x123456fb)
  foliage = m.segment_bounds(true)
  raise "Missing wind margin" if foliage[0] >= -~0.51 || foliage[5] <= ~0.505
  m.upload(1)
  s.close
  << "PASS disjoint shadow ranges, transformed casters, unmarked tails, unload and foliage bounds"
  sea = Tureal:Scene.new(640,480,"assets/shaders")
  sea.camera.reset(0,0,~4.0)
  sea.camera.turn(-sea.camera.yaw)
  sea.camera.tilt(~1.5706)
  sea.night = ~1.0
  sea.mesh.block(0,-1,0,6,1,6,0xffffffff)
  sea.mesh.upload(0)
  sea.add(0,2).casts = false
  sea.mesh.block(0,0,0,~0.25,~1.4,2,0x557799ff)
  sea.mesh.upload(1)
  sea.add(1)
  sea.stationary([Tureal:Light.new(6,[~9.0,1,1],12,35).place(-1,2,0).aim(1,-1,0)])
  free = red(photo(sea,"sea-open"),440)
  sea.local_shadows.resolution(128)
  blocked = red(photo(sea,"sea-blocked"),440)
  raise "water [free] [blocked]" if free-blocked < 30
  << "PASS spotlight on sea, red channel [free] to [blocked]"
  sea.close
ensure
  ccall("w_tu_close")
