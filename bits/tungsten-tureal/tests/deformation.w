use ../lib/tureal
GC.enable

-> draw(film,lens,t)
  ccall("w_tu_begin",0x000000ff)
  film.render(t,lens,0,0,~10.0)
  ccall("w_tu_end")

-> expect_motion(film,x,y,dx,dy)
  v = film.vector(x,y)
  raise "Unexpected vector at [x],[y] got [v]" if v == nil || (v[0]-dx).abs > ~0.1 || (v[1]-dy).abs > ~0.1 || (v[2]-4).abs > ~0.01

-> shade(s,t,mirror = false)
  pixels = u8[480*320*4]
  ccall("w_tu_begin",0x041624ff)
  s.depth(0,0,~12.0,false,true,t)
  s.view(t,mirror ? s.camera.reflected(0) : s.camera,mirror)
  raise "Readback" if !ccall("w_tu_read_rgba",pixels)
  ccall("w_tu_end")
  pixels[(160*480+320)*4]

raise "Window" if !ccall("w_tu_open","Deformation",480,320,true)
begin
  s = Tureal:Scene.new(480,320,"assets/shaders")
  s.shadow_quality(512)
  fn_path = "tests/translate.glsl"
  s.deform(3,fn_path,"tests/temporal.fs",~1.5)
  s.deform_controls(3,0,~0.2)
  s.mesh.quad([-~0.35,-~0.35,0],[~0.35,-~0.35,0],[~0.35,~0.35,0],[-~0.35,~0.35,0],0xffffffff)
  s.mesh.upload(0)
  left = s.add(0,3).place(-~1.2,0,0)
  right = s.batch(0)
  right.shader = 3
  right.instance(~1.2,0,0)
  right.instance(~1.2,~1.1,0)
  b = right.bounds(1)
  raise "Envelope [b]" if (b[0]+~0.65).abs > ~0.01 || (b[4]-~2.95).abs > ~0.01
  film = s.film("assets/shaders")
  film.antialias(true)
  lens = Tureal:Lens.new(0,0,4,0,0,0,45)
  draw(film,lens,0)
  right.x = -~0.4
  draw(film,lens,1)
  expect_motion(film,143,160,~19.31,0)
  expect_motion(film,337,160,-~19.31,0)
  expect_motion(film,337,54,-~19.31,0)
  draw(film,lens,1)
  raise "Paused" if film.moving != 0 || film.vector(143,160) != nil
  s.deform_controls(3,~0.4)
  draw(film,lens,1)
  expect_motion(film,163,160,~19.31,0)
  failed = false
  # Both the surface and the shadow program are legal. Only the motion
  # program declares oldDepth, so this fails on the third link.
  File.write("build/deform-bad.glsl","vec3 oldDepth;\n"+File.read(fn_path))
  begin
    s.deform(3,"build/deform-bad.glsl","tests/temporal.fs",~0.1)
  rescue error
    failed = true
  raise "Did not preserve material" if !failed || !s.deformed?(3) || b[4] != right.bounds(1)[4]
  s.deform_controls(3,~0.5)
  draw(film,lens,1)
  expect_motion(film,172,160,~9.657,0)
  s.deform(3,fn_path,"tests/temporal.fs",~1.5)
  draw(film,lens,2)
  raise "Replayed after replacing function" if film.moving != 0
  rig = Tureal:Rig.new
  rig.joint(-1,0,0,0)
  rig.bind
  pose = Tureal:Pose.new(rig).update
  s.mesh.weights(0)
  s.mesh.quad([-~0.3,-~0.3,0],[~0.3,-~0.3,0],[~0.3,~0.3,0],[-~0.3,~0.3,0],0xffffffff)
  s.mesh.upload(1)
  s.add(1,3).skin(pose).place(-~0.5,0,0)
  draw(film,lens,2)
  pose.local[0][0] = [0,~0.1,0]
  pose.update
  s.deform_controls(3,~0.6)
  draw(film,lens,2)
  expect_motion(film,250,150,~9.657,-~9.657)
  film.reset_history
  draw(film,lens,3)
  raise "Cut" if film.moving != 0
  left.place(-~3.3,0,0)
  s.deform_controls(3,~1.2)
  draw(film,lens,3)
  s.deform_controls(3,~1.3)
  draw(film,lens,3)
  expect_motion(film,47,160,~9.657,0)
  s.fragment(3,"tests/temporal.fs")
  raise "Stale material" if s.deformed?(3) || right.bounds(1)[4] > ~1.5
  draw(film,lens,4)
  raise "Previous shader replayed" if film.moving != 0
  s.close
  << "PASS deformed bounds, instances, motion, controls, live reload, skin, pause and camera cuts"

  s = Tureal:Scene.new(480,320,"assets/shaders")
  s.camera.reset(0,0,~4.0)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~0.0001)
  s.night = ~1.0
  s.mesh.quad([-3,-2,0],[3,-2,0],[3,2,0],[-3,2,0],0xb5ae9aff)
  s.mesh.upload(0)
  s.add(0)
  s.stationary([Tureal:Light.new(6,[~8.0,~3.0,~0.4]).place(-1,0,2)])
  s.deform(3,fn_path,"assets/shaders/land.fs",~2.1)
  s.mesh.block(0,-1,1,~0.32,2,~0.14,0x566877ff)
  s.mesh.upload(1)
  wall = s.add(1,3)
  lit = shade(s,0)
  atlas = s.local_shadows
  atlas.resolution(128)
  atlas.cached = true
  s.deform_controls(3,0,2)
  [false,true].each ->(layered)
    atlas.layered = layered
    dark = shade(s,0)
    raise "Caster missed [dark] / [lit]" if lit-dark < 55
    raise "Mirror" if shade(s,0,true) != dark
    raise "Stale shadow" if shade(s,1) != lit
    raise "Did not restore" if shade(s,0) != dark
    wall.coverage("mask",~1.1)
    raise "Alpha test" if shade(s,0) != lit
    wall.coverage("opaque")
    raise "Coverage" if shade(s,0) != dark
    wall.visible = false
    raise "Hidden caster" if shade(s,0) != lit
    wall.visible = true
  s.night = ~0.0
  s.sun = [-~1.0,~0.05,~1.0]
  atlas.resolution(0)
  s.stationary([])
  s.reflection.room([0,0,2],[-3,-3,-3,3,3,3],64)
  s.reflection.cached = true
  covered = shade(s,0)
  clear = shade(s,1)
  raise "Sun [covered] vs [clear]" if clear-covered < 20 || s.reflection.faces != 6
  wall.visible = false
  raise "Reused stale cube" if shade(s,1) != clear || s.reflection.faces != 6
  shade(s,1)
  raise "Static cube" if s.reflection.faces != 0
  wall.visible = true
  s.release_shader(3)
  wall.shader = 1
  raise "Sun mismatch" if shade(s,0) != covered
  s.deform(3,fn_path,"tests/temporal.fs",~1.5)
  s.release_surface(3)
  raise "Surface retained animation" if s.deformed?(3)
  s.close
  << "PASS moving sun and local shadows, mirrored receiver, mask, layered cache, cube and removal"
ensure
  ccall("w_tu_close")
