use ../lib/tureal
GC.enable

-> capture(film,lens,time = ~0.0)
  frame = u8[480*320*4]
  ccall("w_tu_begin",0x000000ff)
  film.render(time,lens,0,0,~10.0)
  raise "Readback" if !ccall("w_tu_read_rgba",frame)
  ccall("w_tu_end")
  frame

-> error_sum(a,b)
  error = 0
  100.times ->(y)
    150.times ->(x)
      i = ((y+110)*480+x+165)*4
      error += (a[i]-b[i]).abs
  error

# Move across the fine pattern by roughly 1/16 pixel per frame. The
# same window covers the interior throughout both camera passes.
-> pan(film,lens,temporal)
  film.antialias(temporal)
  film.reset_history
  total = 0
  previous = nil
  36.times ->(i)
    x = i*~0.00065
    lens.look(x,0,4,x,0,0,45)
    frame = capture(film,lens)
    total += error_sum(previous,frame) if i >= 12
    previous = frame
  total

# Finish at the exact pose and jitter index of a stationary reference.
# A one-pixel step keeps each history sample on the pixel lattice.
-> slide(film,lens,surface,mode,step)
  film.velocity(mode)
  film.reset_history
  frame = nil
  17.times ->(i)
    surface.x = (i-16)*step
    frame = capture(film,lens)
  frame

raise "Window" if !ccall("w_tu_open","Temporal",480,320,true)
begin
  s = Tureal:Scene.new(480,320,"assets/shaders")
  s.shadow_quality(512)
  s.fragment(3,"tests/temporal.fs")
  s.mesh.block(0,-4,-~0.1,10,8,~0.1,0xffffffff)
  s.mesh.upload(0)
  surface = s.add(0,3)
  s.mesh.block(0,-1,1,2,2,~0.1,0xffffffff)
  s.mesh.upload(1)
  block = s.add(1,3)
  block.visible = false
  film = s.film("assets/shaders")
  film.shafts = false
  film.bloom = false
  lens = Tureal:Lens.new(0,0,4,0,0,0,45)
  spatial = capture(film,lens)
  film.antialias(true)
  first = capture(film,lens)
  raise "First frame" if error_sum(spatial,first) > 15000 || film.samples != 1
  16.times ->(i) capture(film,lens)
  settled = capture(film,lens)
  raise "Inactive history" if error_sum(first,settled) < 60000 || film.samples < 8
  delta = error_sum(settled,capture(film,lens))
  << "Fine pattern: [error_sum(first,settled)] initial difference, [delta] between settled frames"
  raise "Unstable history" if delta >= error_sum(first,settled)
  block.visible = true
  covered = capture(film,lens)
  mid = (160*480+240)*4
  raise "Stale occlusion" if covered[mid+1] > 50
  block.visible = false
  uncovered = capture(film,lens)
  raise "Stale foreground" if (uncovered[mid]-uncovered[mid+1]).abs > 3
  lens.look(2,0,4,2,0,0,45)
  cut = capture(film,lens)
  raise "Cut" if film.samples != 1
  film.antialias(false)
  raise "Cut changed lighting" if error_sum(cut,capture(film,lens)) > 15000
  film.antialias(true)
  capture(film,s.camera)
  capture(film,s.camera)
  raise "Orbit" if film.samples != 2
  single = pan(film,lens,false)
  accumulated = pan(film,lens,true)
  << "Slow pan, 24 frame differences: [single] spatial, [accumulated] temporal"
  raise "No reduction in shimmer" if single == 0 || accumulated >= single
  lens.look(0,0,4,0,0,0,45)
  step = ~4.0*Math.tan(~0.392699081698724) / 160
  still = slide(film,lens,surface,1,~0.0)
  camera = error_sum(still,slide(film,lens,surface,0,step))
  tracked = error_sum(still,slide(film,lens,surface,1,step))
  << "Moving pattern vs stationary: [camera] camera, [tracked] objects"
  raise "Untracked pattern" if camera == 0 || tracked >= camera
  s.close
  << "PASS temporal convergence, depth rejection, cut reset, toggles and orthographic view"

  # Opposing velocities on two placements of the same mesh. The
  # projected movement at z=0 is 0.2 * 160 / (4 * tan(22.5 degrees)).
  s = Tureal:Scene.new(480,320,"assets/shaders")
  s.shadow_quality(512)
  s.fragment(3,"tests/temporal.fs")
  s.mesh.quad([-~0.45,-~0.45,0],[~0.45,-~0.45,0],[~0.45,~0.45,0],[-~0.45,~0.45,0],0xffffffff)
  s.mesh.upload(0)
  left = s.add(0,3).place(-~1.2,0,0)
  right = s.batch(0)
  right.shader = 3
  right.instance(~1.2,0,0)
  right.instance(~1.2,~1.1,0)
  film = s.film("assets/shaders")
  film.antialias(true)
  lens.look(0,0,4,0,0,0,45)
  capture(film,lens)
  left.x = -~1.0
  right.x = -~0.2
  capture(film,lens)
  a = film.vector(143,160)
  b = film.vector(337,160)
  << "Opposing placements [a] [b]"
  raise "Velocity" if film.moving != 3 || a == nil || b == nil || (a[0]-~19.31).abs > ~0.1 || (b[0]+~19.31).abs > ~0.1
  raise "Velocity jitter or depth" if a[1].abs > ~0.01 || (a[2]-4).abs > ~0.02
  raise "Second instance" if film.vector(337,54) == nil
  capture(film,lens)
  raise "Stale vector" if film.moving != 0 || film.vector(143,160) != nil
  # Signed diagnostics are in output pixels, including on an odd
  # 67-percent raster. Never inherit motion across a scale switch.
  [50,67,75,83,100].each ->(pct)
    film.render_scale(pct)
    left.x = -~1.2
    capture(film,lens)
    raise "Old resolution history" if film.moving != 0 || film.samples != 1
    left.x = -~1.0
    capture(film,lens)
    v = film.vector(143,160)
    raise "Scaled velocity [pct] [v]" if v == nil || (v[0]-~19.31).abs > ~0.1 || v[1].abs > ~0.01
    raise "Out of range" if film.vector(-1,200) != nil || film.vector(480,150) != nil
  film.render_scale(0)
  [83,75,67].each_with_index ->(percent,i)
    38.times ->(k) film.frame_time(25)
    left.x = -~1.0+~0.05*(i+1)
    capture(film,lens)
    v = film.vector(143,160)
    raise "Lost adaptive history [percent]" if film.percent != percent || film.samples != 3+i || v == nil || (v[0]-~4.83).abs > ~0.1
  film.render_scale(100)
  left.x = -~1.0
  capture(film,lens)
  raise "Manual return to native" if film.samples != 1 || film.automatic?
  << "PASS automatic scale preserves motion and full-resolution history"
  << "PASS scaled motion in output pixels and history rejection at five resolutions"
  cover = s.add(0,3).place(-~0.75,0,1)
  left.x = -~0.9
  capture(film,lens)
  raise "Wrote through occluder" if film.vector(143,160) != nil
  rig = Tureal:Rig.new
  rig.joint(-1,0,0,0)
  rig.bind
  pose = Tureal:Pose.new(rig).update
  s.mesh.weights(0)
  s.mesh.quad([-~0.3,-~0.3,0],[~0.3,-~0.3,0],[~0.3,~0.3,0],[-~0.3,~0.3,0],0xffffffff)
  s.mesh.upload(1)
  s.add(1,3).skin(pose)
  capture(film,lens)
  pose.local[0][0] = [0,~0.1,0]
  pose.update
  capture(film,lens)
  c = film.vector(240,150)
  << "Joint movement [c]"
  raise "Skin motion" if c == nil || (c[1]+~9.657).abs > ~0.1
  film.reset_history
  capture(film,lens)
  raise "Vector after cut" if film.moving != 0
  << "PASS opposite velocities, depth occlusion, instancing, skeletal animation and history reset"
  s.close

  s = Tureal:Scene.new(480,320,"assets/shaders")
  s.shadow_quality(512)
  s.fragment_source(3,"#version 330\nout vec4 c; void main(){c=vec4(.01,.04,.2,1.);}")
  s.fragment_source(4,"#version 330\nout vec4 c; void main(){c=vec4(.12,1.,.03,.8);}")
  s.mesh.quad([-~0.25,-~0.25,0],[~0.25,-~0.25,0],[~0.25,~0.25,0],[-~0.25,~0.25,0],0xffff00fb)
  s.mesh.upload(0)
  blade = s.add(0,3)
  blade.vertex_tags = true
  film = s.film("assets/shaders")
  film.antialias(true)
  film.bloom = false
  film.shafts = false
  capture(film,lens)
  capture(film,lens,~0.8)
  wind = film.vector(240,160)
  raise "Missing wind" if wind == nil || wind[0] < ~1.1 || wind[0] > ~2.0
  capture(film,lens,~0.8)
  raise "Paused wind" if film.moving > 0
  blade.vertex_tags = false
  capture(film,lens,~1.6)
  raise "Untagged material" if film.moving > 0
  pane = s.add(0,4).place(0,0,1)
  pane.coverage("blend")
  pane.casts = false
  pane.scale = ~0.5
  film.velocity(3)
  mask = capture(film,lens)
  raise "Blend invisible" if mask[mid] < 120 || mask[mid] <= mask[mid+2]
  raise "Opaque reacted" if mask[mid+21*4] > 55
  film.mist(~0.3,1,5,35)
  film.occlusion(~0.6,2)
  raise "History after atmospheric change" if film.samples != 0
  mask = capture(film,lens)
  raise "Fog erased blend mask" if mask[mid] < 120 || mask[mid] <= mask[mid+2]
  raise "Mist incorrectly marked reactive" if mask[mid+21*4] > 100
  pane.z = -1
  mask = capture(film,lens)
  raise "Occluded blend" if mask[mid] > 100
  film.mist(0)
  film.occlusion(1,0)
  raise "Occluded blend without mist" if capture(film,lens)[mid] > 55
  pane.z = 1
  pane.coverage("add")
  raise "Additive invisible" if capture(film,lens)[mid] < 120
  pane.visible = false
  raise "Old blend" if capture(film,lens)[mid] > 55
  film.velocity(1)
  base = capture(film,lens)
  pane.visible = true
  capture(film,lens)
  pane.visible = false
  clean = capture(film,lens)
  raise "Stale blend" if (clean[mid+1]-base[mid+1]).abs > 1
  << "PASS wind [wind], paused time, transparency mask, occlusion, additive effects and removal"
  s.close
ensure
  ccall("w_tu_close")
