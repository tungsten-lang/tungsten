# Compare complete velocity planes for the single and block upload paths.
# Keep original instance IDs while the camera compacts the visible set.
use ../lib/tureal
use velocity_error
GC.enable

-> coverage_cases
  a = u8[72]
  b = u8[72]
  9.times ->(p)
    # 0x3c00 is 1.0 in the depth and coverage fields.
    b[p*8+5] = 60
    b[p*8+7] = 60
    if p != 4
      a[p*8+5] = 60
      a[p*8+7] = 60
  raise "Gap" if velocity_gain(a,b,3,3,4) != 8
  raise "Loss" if velocity_gain(b,a,3,3,4) != 0
  a[7] = 0
  raise "Open edge" if velocity_gain(a,b,3,3,4) != 0
  a[7] = 60
  b[37] = 64
  raise "Depth" if velocity_gain(a,b,3,3,4) != 0
  b[37] = 60
  b[33] = 60
  raise "Incoherent motion" if velocity_gain(a,b,3,3,4) != 0
  << "PASS distinguish isolated coverage gains, losses, open edges, depth and motion faults"

-> left_only(a,b) (u8[] u8[]) i64
  count = 0
  i = 0
  while i < 640*400*4
    if a[i] != b[i]
      return -1 if i%(640*4) >= 320*4
      count += 1
    i += 1
  count

+ VelocityTest
  ro :film
  -> new(enabled)
    @scene = Tureal:Scene.new(640,400,"assets/shaders")
    @scene.shadow_quality(512)
    @scene.fragment(3,"tests/temporal.fs")
    @scene.deform(4,"tests/translate.glsl","tests/temporal.fs",~0.5)
    @scene.deform_controls(4,~0.01,~0.2)
    @lens = Tureal:Lens.new(0,0,5,0,0,0,45)
    @film = @scene.film("assets/shaders")
    raise "Stale view" if @film.flow_view || @film.redisplay
    @film.antialias(true)
    @inspect = enabled
    @film.batch_velocity = enabled
    @scene.culling = false
    @mesh = @scene.mesh
    tile(0)
    @tiles = @scene.batch(0)
    @tiles.shader = 3
    @scene.load_model(0,"tests/factors.gltf")
    @boats = @scene.batch(0,true)
    @boats.coverage("opaque",~0.0,true)
    @rig = Tureal:Rig.new
    @rig.joint(-1,0,0,0)
    @rig.bind
    @mesh.weights(0)
    tile(1)
    @a = @scene.batch(1)
    @b = @scene.batch(1)
    [@a,@b].each_with_index ->(node,k)
      node.shader = 4
      3.times ->(i)
        node.instance((i-1)*~0.44,~1.45-k*~0.31,~0.3,~1.4)
      node.visible = false

  -> tile(slot)
    @mesh.quad([-~0.06,-~0.06,0],[~0.06,-~0.06,0],[~0.06,~0.06,0],[-~0.06,~0.06,0],0xffffffff)
    @mesh.upload(slot)

  -> pose(y)
    p = Tureal:Pose.new(@rig)
    p.local[0][0] = [0,y,0]
    p.update

  -> frame(j)
    @tiles.clear_instances
    257.times ->(i)
      x = (i%21-10)*~0.26
      dx = (i%2 == 0 ? ~0.012 : -~0.012)*j
      @tiles.instance(x+dx,(i / 21-6)*~0.18,0,~1.0+i%4*~0.04,dx+i*~0.02)
    if j == 2
      @scene.culling = true
      @lens.look(1,0,~2.4,1,0,0,45)
      @tiles.shader = 4
      @tiles.reset_motion
      4.times ->(i) @boats.instance(i-2,~0.35,-1,~0.25)
    @boats.x = -j*~0.03
    if j >= 2
      @a.visible = true
      @b.visible = true
      left = pose(j*~0.014)
      @a.skin(left)
      @b.skin(j == 3 ? left : pose(-j*~0.025))
    @lens.look(~0.1,0,~4.5,0,0,0,45) if j == 4
    @film.reset_history if j == 6
    @tiles.reset_motion if j == 8
    @film.batch_velocity = false if j == 9
    @film.render_scale(67) if j == 10
    ccall("w_tu_begin",0x112836ff)
    @film.render(j*~0.04,@lens,0,0,~8.0)
    rgba = ByteArray.new(640*400*4)
    raise "Missing RGB" if !ccall("w_tu_read_rgba",rgba)
    if @inspect && [1,4,11].include?(j)
      split = ByteArray.new(640*400*4)
      raise "Overlay" if !@film.flow_view || !ccall("w_tu_read_rgba",split)
      raise "Divider [j]" if left_only(rgba,split) < 5000
      raise "Restore [j]" if !@film.redisplay || !ccall("w_tu_read_rgba",split) || rgba != split
    ccall("w_tu_end")
    planes = @film.view_snapshot
    raise "Missing surface" if planes.include?(nil)
    planes.push(rgba)
    planes

  -> close
    @scene.close

coverage_cases()
raise "Device" if !ccall("w_tu_open","Motion history",640,400,true)
begin
  reference = VelocityTest.new(false)
  grouped = VelocityTest.new(true)
  begin
    12.times ->(j)
      a = reference.frame(j)
      b = grouped.frame(j)
      film = grouped.film
      expected = reference.film.moving
      raise "Submission [j]" if expected != film.moving || reference.film.motion_calls != expected
      raise "Cut [j]" if [0,2,4,6].include?(j) && film.motion_calls != 0
      raise "Tail [expected] / [film.motion_calls]" if j == 1 && (expected != 257 || film.motion_calls != 3)
      raise "No grouping [j], [expected] / [film.motion_calls]" if [3,5,7].include?(j) && film.motion_calls >= expected
      raise "Toggle" if j == 9 && film.motion_calls != expected
      raise "Plane count" if a.size != b.size
      a.each_with_index ->(bytes,k)
        raise "Changed plane [k] at [j]" if bytes != b[k]
    << "PASS 257 moving transforms to three calls, opposing velocities, skin, deformation, imported primitives, culling, reset and cut"
    << "PASS half-screen motion view, unchanged history and exact display restore at 100 and 67 percent"
  ensure
    reference.close
    grouped.close
ensure
  ccall("w_tu_close")
