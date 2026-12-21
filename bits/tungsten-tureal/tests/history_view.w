# At a half-pixel offset the interpolated depth of two unrelated old
# surfaces can agree with the new one. Neither texel represents it.
use ../lib/tureal
GC.enable

-> panel(scene,id,l,r,z)
  scene.mesh.quad([l,-3,z],[r,-3,z],[r,3,z],[l,3,z],0xffffffff)
  scene.mesh.upload(id)
  scene.add(id,3)

-> rgb(frame,x)
  i = (160*480+x)*4
  [frame[i],frame[i+1],frame[i+2]]

-> draw_history(film,lens,show)
  ccall("w_tu_begin",0x000000ff)
  film.render(~0.0,lens,0,0,~10.0)
  image = u8[480*320*4]
  if show
    regular = u8[480*320*4]
    raise "Readback" if !ccall("w_tu_read_rgba",regular)
    before = film.history_snapshot
    raise "Partial" if !film.history_view(~0.6) || !ccall("w_tu_read_rgba",image)
    raise "Split" if rgb(regular,240) == rgb(image,240) || rgb(regular,290) != rgb(image,290)
    raise "Full" if !film.history_view(~1.0)
    raise "Modified history" if film.history_snapshot != before
  raise "Readback" if !ccall("w_tu_read_rgba",image)
  ccall("w_tu_end")
  image

raise "Window" if !ccall("w_tu_open","History",480,320,true)
begin
  scene = Tureal:Scene.new(480,320,"assets/shaders")
  scene.shadow_quality(512)
  scene.fragment(3,"tests/coverage.fs")
  scene.uniform(3,"pitch",[~1.0])
  scene.uniform(3,"constantLight",[~0.3])
  left = panel(scene,0,-4,0,1)
  right = panel(scene,1,0,4,-1)
  middle = panel(scene,2,-4,4,0)
  film = scene.film("assets/shaders")
  film.antialias(true)
  film.velocity(0)
  lens = Tureal:Lens.new(0,0,4,0,0,0,45)
  [false,true].each ->(weighted)
    film.history_filter(true,weighted)
    raise "Stale replay" if film.history_view()
    left.visible = true
    right.visible = true
    middle.visible = false
    lens.look(0,0,4,0,0,0,45)
    cold = rgb(draw_history(film,lens,true),240)
    raise "Cold weight" if cold[0] <= cold[1]
    left.visible = false
    right.visible = false
    middle.visible = true
    x = -~0.00517766953
    lens.look(x,0,4,x,0,0,45)
    edge = rgb(draw_history(film,lens,true),240)
    << "Weighted [weighted], first [cold], disocclusion [edge]"
    raise "Depth cancellation" if (edge[0]>edge[1]) != weighted
  [100,67].each ->(scale)
    film.render_scale(scale)
    frames = [false,true].map ->(show)
      film.reset_history
      5.times ->(i)
        color = rgb(draw_history(film,lens,show),240)
        raise "Stationary weight" if i == 4 && show && color[1] < 3*color[0]
      draw_history(film,lens,false)
    raise "Replay affected next frame" if frames[0] != frames[1]
  # Resizing can recover an old velocity texture with nonzero pixels.
  # Check both the composed frame and the inspector across a stop,
  # a resize, a camera pan and the first subsequent object motion.
  film.velocity(1)
  sequences = [false,true].map ->(reuse)
    film.reuse_velocity = reuse
    film.reset_history
    images = []
    [100,100,100,100,67,67,100,100,100,100,100].each_with_index ->(scale,i)
      film.render_scale(scale)
      middle.x = i == 0 ? ~0.0 : i < 9 ? ~0.1 : ~0.2
      pan = i >= 8 ? ~0.015 : ~0.0
      lens.look(pan,0,4,pan,0,0,45)
      frame = draw_history(film,lens,false)
      moving = i == 1 || i == 9
      v = film.vector(240,160)
      raise "Velocity sequence [i]" if moving != (v != nil) || moving != (film.moving > 0)
      raise "Previous pose" if i == 9 && (v[0]-~9.657).abs > ~0.03
      ccall("w_tu_begin",0x000000ff)
      flow = u8[480*320*4]
      raise "Flow" if !film.flow_view(~1.0) || !ccall("w_tu_read_rgba",flow)
      ccall("w_tu_end")
      images.push([frame,flow])
    images
  raise "Velocity reuse changed image" if sequences[0] != sequences[1]
  << "PASS identical frames and flow across stops, resizes, camera pan and restart"
  film.antialias(false)
  raise "Disabled" if film.history_view()
  scene.close
  << "PASS depth cancellation, partial replay and untouched native and scaled histories"
ensure
  ccall("w_tu_close")
