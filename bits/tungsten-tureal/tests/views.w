# Compare unchanged poses, off-screen shadow texels and linear targets.
# Rewind temporal history and replay the identical moving camera on each path.
use ../game/app
GC.enable

-> capture(coast,time)
  pixels = ByteArray.new(1440*900*4)
  ccall("w_tu_begin",0x0d3444ff)
  coast.draw(time)
  raise "Fallback" if coast.film_error != ""
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  planes = coast.film.view_snapshot
  ccall("w_tu_end")
  raise "Missing view" if planes.include?(nil)
  planes.push(pixels)
  planes

-> compare(a,b,label)
  raise "View count [label]" if a.size != b.size
  a.each_with_index ->(plane,i)
    raise "Different pixels [label] plane [i]" if plane != b[i]

-> check(app,label,x,z,span)
  camera = app.camera
  camera.reset(x,z,span)
  coast = app.coast
  coast.settle
  scene = coast.scene
  coast.shore_lookup(false)
  scene.cell_culling = false
  plain = capture(coast,~2.12)
  total = scene.submitted+coast.film.reflected
  sun = scene.casters
  raise "Unexpected reuse" if scene.reused+scene.shadow_reused+coast.film.mirror_reused != 0
  coast.shore_lookup(true)
  scene.cell_culling = true
  compare(plain,capture(coast,~2.12),label)
  shown = scene.submitted+coast.film.reflected
  reuse = scene.reused+scene.shadow_reused+coast.film.mirror_reused
  << "[label] views [shown] of [total], sun [scene.casters] of [sun], reused [reuse]"
  raise "Submission count" if shown > total || scene.casters > sun
  raise "No fine visibility" if span < 15 && (shown >= total || scene.casters >= sun)
  if span > 80
    << "Overview [coast.overview.bytes] bytes [scene.calls] calls"
    raise "Overview" if !coast.overview.active || scene.calls >= 30
  else
    raise "No reuse" if reuse == 0

-> orbit(app)
  coast = app.coast
  camera = app.camera
  frames = []
  coast.graphics.change(8)
  [false,true].each ->(fine)
    coast.shore_lookup(fine)
    coast.scene.cell_culling = fine
    # Start both orbits outside the detail retention band.
    camera.reset(40,36,~85.0)
    coast.settle
    coast.film.reset_history
    9.times ->(i)
      camera.reset(~40.0+i*~0.041,44,~12.5)
      camera.turn(~0.13+i*~0.012-camera.yaw)
      camera.tilt(~0.38+i*~0.06)
      coast.settle
      frame = capture(coast,~1.0+i*~0.07)
      if fine
        compare(frames[i],frame,"motion [i]")
      else
        frames.push(frame)
  raise "Missing motion" if frames.last.size != 5
  coast.graphics.change(8)

raise "Window" if !ccall("w_tu_open","View parity",1440,900,true)
begin
  game = Tidelight:App.new("assets","build/views-"+Random.uuid.to_s,true)
  game.act("map6")
  game.daylight(~0.27)
  check(game,"voyage",40,44,~12.5)
  game.act("edit")
  check(game,"editor",40,44,~12.5)
  check(game,"overview",40,36,~85.0)
  coast = game.coast
  mesh = coast.scene.mesh
  raise "Overwrite" if mesh.pack(256,[256],9000000) != nil
  raise "Budget" if mesh.pack(242,[coast.sectors[43].slot],1) != nil && coast.sectors[43].ground.visible
  grid = game.session.level.grid
  i = grid.index(40,44)
  old = grid.tiles[i]
  grid.tiles[i] = old == "f" ? "g" : "f"
  game.rebuild
  raise "Stale overview" if coast.overview.bytes != 0
  check(game,"edited",40,36,~85.0)
  grid.tiles[i] = old
  game.rebuild
  check(game,"restored",40,36,~85.0)
  game.act("profile")
  game.frame("build/views-packed.png")
  raise "Missing packed overlay" if !coast.overview.active
  check(game,"edge",65,12,~10.0)
  game.frame("build/views-detail.png")
  raise "Stale overlay" if coast.overview.active
  game.act("profile")
  orbit(game)
  raise "No cached pack" if coast.overview.bytes == 0
  game.act("leave")
  game.act("map7")
  game.act("edit")
  raise "Leaked pack" if coast.overview.bytes != 0
  game.daylight(~1.0)
  check(game,"night",10,9,~13.8)
  game.coast.scene.close
  << "PASS sun, planar reflection, camera, motion and resolved pixels"
ensure
  ccall("w_tu_close")
