use ../lib/tureal
GC.enable

-> render(s,name,reflected = false)
  ccall("w_tu_begin",0x020607ff)
  if reflected
    s.depth(0,0,~12.0)
    s.view(~0.0,s.camera.reflected(0),true)
  else
    s.render(~0.0,0,0,~12.0)
  path = "build/indirect-"+name+".png"
  raise "capture" if !ccall("w_tu_capture",path)
  ccall("w_tu_end")
  png_decode(File.binread(path)).rgba

-> bounce_pixel(pixels,x,y)
  at = (640*y+x)*4
  [pixels[at],pixels[at+1],pixels[at+2]]

-> room
  s = Tureal:Scene.new(640,480,"assets/shaders")
  s.camera.reset(0,0,~3.0)
  s.camera.turn(-s.camera.yaw)
  s.camera.tilt(~1.5706)
  s.shadow_quality(1024)
  s.sun = [~0.9,~0.1,~0.1]
  s.irradiance.region(0,1,0,~0.2)
  s.irradiance.sunlight = [~1.5,~1.5,~1.5]
  s.irradiance.cached = true
  s.mesh.block(0,-1,0,10,1,10,0xa4a4a4ff)
  s.mesh.upload(0)
  s.add(0)
  # Wall faces right, entirely outside the 4x3 field of view.
  s.mesh.block(-~2.32,0,0,~0.2,3,8,0xff0404ff)
  s.mesh.upload(1)
  s.add(1)
  s

raise "window" if !ccall("w_tu_open","Indirect light",640,480,true)
begin
  s = room()
  v = s.irradiance
  off = render(s,"direct")
  v.gain(~1.0)
  on = render(s,"bounce")
  dark = bounce_pixel(off,93,240)
  bright = bounce_pixel(on,93,240)
  << "Offscreen reflector [dark] to [bright], [v.triangles] triangles, [v.calls] calls"
  raise "No transfer" if bright[0]-dark[0] < 12 || (bright[1]-dark[1]).abs > 2 || v.calls == 0
  raise "Cache" if render(s,"cached") != on || v.calls != 0
  v.iterations(2)
  two = render(s,"two")
  raise "No second bounce" if v.passes != 2 || two == on || v.calls != 0
  v.iterations(4)
  four = render(s,"four")
  raise "No higher bounces" if v.passes != 4 || four == two || v.calls != 0
  raise "Frame feedback" if render(s,"four-again") != four
  << "PASS two and four diffuse bounces reuse surfaces without previous-frame light"
  v.sunlight = [0,0,0]
  raise "Stale lighting" if render(s,"black") != off || v.calls != 0
  v.iterations(1)
  v.sunlight = [~1.5,~1.5,~1.5]
  # Stop sunlight at the cloud deck. Direct and bounced contributions
  # from the offscreen wall must both vanish without rebuilding paths.
  s.clouds = Tureal:CloudLayer.new(11,5,1,1,1,1)
  covered = render(s,"covered")
  raise "Cloud layer" if covered == off || v.calls != 0 || v.updated_paths != 0
  v.gain(~0.0)
  raise "Leaking indirect sun" if render(s,"covered-direct") != covered
  s.clouds = nil
  raise "Direct light restore" if render(s,"uncovered") != off
  v.gain(~1.0)
  raise "Stale cloud layer" if render(s,"sunbreak") != on
  << "PASS Complete cloud shadow blocks direct and bounced sun, clearing restores both"
  wall = s.nodes.last
  # Edits made with the effect switched off must survive until the
  # next capture. The wall and its footprint lie outside the camera.
  v.gain(~0.0)
  s.invalidate_bounds(wall.bounds)
  wall.visible = false
  raise "Rebuilt while disabled" if render(s,"edit-disabled") != off || v.calls != 0
  v.gain(~1.0)
  raise "Left old wall in grid" if render(s,"edit-hidden") != off || v.voxels == 0 || v.voxels >= 96*96*24
  wall.visible = true
  s.invalidate_bounds(wall.bounds)
  raise "Missing restored wall" if render(s,"edit-restored") != on
  s.invalidate_bounds([20,0,20,24,8,24])
  raise "Unrelated change" if render(s,"edit-distant") != on || v.voxels != 0
  << "PASS deferred wall removal, partial restoration and out-of-volume edits"
  wall.coverage("mask",~1.1)
  s.invalidate_geometry
  raise "Cutout" if render(s,"mask") != off
  wall.coverage("blend")
  s.invalidate_geometry
  raise "Glass" if render(s,"glass") != off
  wall.coverage("opaque")
  s.invalidate_geometry
  raise "Restore" if render(s,"restored") != on
  s.mesh.block(-~1.99,0,0,~0.22,3,8,0x010101ff)
  s.mesh.upload(2)
  divider = s.add(2)
  s.invalidate_bounds(divider.bounds)
  shade = bounce_pixel(render(s,"occluded"),93,240)
  << "Divider [shade]"
  raise "Leaking" if shade[0]-dark[0] > 3
  divider.visible = false
  s.invalidate_bounds(divider.bounds)
  raise "Remove" if render(s,"removed") != on
  other = room()
  raise "Scene isolation" if render(other,"other") != off
  other.close
  raise "Volume lost" if render(s,"revisit") != on
  v.gain(~0.0)
  raise "Disable" if render(s,"off") != off
  # No direct contribution to the part of the floor under test. The
  # spotlight is horizontal and shines only on the offscreen red wall.
  v.sunlight = [0,0,0]
  v.gain(~1.0)
  light = Tureal:Light.new(5,[~12.0,~12.0,~12.0],19,30).place(-~0.85,~1.2,0)
  s.local_shadows.resolution(128)
  light.aim(-1,0,0)
  s.lights.push(light)
  moving = render(s,"spot")
  v.gain(~0.0)
  base = render(s,"spot-direct")
  raise "Direct spill" if bounce_pixel(base,93,240) != dark
  v.gain(~1.0)
  spot = bounce_pixel(moving,93,240)
  << "Spotlight [dark] to [spot]"
  raise "No indirect spotlight" if spot[0]-dark[0] < 10 || (spot[1]-dark[1]).abs > 2
  s.lights.clear
  s.stationary([light])
  raise "Stationary mismatch" if render(s,"stationary") != moving || v.calls > 0
  light.aim(0,1,0)
  s.stationary([light])
  raise "Aim" if render(s,"aim") != off
  s.stationary([])
  # A blue emission texture lights a white floor even with no lights.
  wall.texture = 0
  texels = u8[4]
  texels[2] = 255
  texels[3] = 255
  s.pixels(0,1,1,texels,5)
  s.invalidate_geometry
  blue = bounce_pixel(render(s,"emitted"),93,240)
  << "Emission [dark] to [blue]"
  raise "No emission" if blue[2]-dark[2] < 10 || (blue[0]-dark[0]).abs > 2
  v.region(100,1,0,~0.2)
  raise "Outside volume" if render(s,"far") != off
  v.region(0,1,0,~0.2)
  raise "Recenter" if bounce_pixel(render(s,"returned"),93,240) != blue
  << "PASS dynamic and indexed lights, aim, emissive maps and grid movement"
  # The reflected camera sees the underside of the slab. Move a source
  # down below it and verify that this pass reads the same probe atlas.
  wall.place(0,-3,0)
  v.region(0,-1,0,~0.2)
  underside = bounce_pixel(render(s,"mirror",true),93,240)
  v.gain(~0.0)
  below = bounce_pixel(render(s,"mirror-direct",true),93,240)
  << "Reflected emission [below] to [underside]"
  raise "Missing reflection" if underside[2]-below[2] < 10 || (underside[0]-below[0]).abs > 2
  # A lamp described by a procedural vertex tag must follow the night
  # fraction without baking the state at the time its geometry appeared.
  wall.visible = false
  s.mesh.block(-~2.32,0,0,~0.2,3,8,0x000000fe)
  s.mesh.upload(3)
  glass = s.add(3)
  glass.vertex_tags = true
  v.region(0,1,0,~0.2)
  v.gain(~1.0)
  raise "Daylight glow" if render(s,"day") != off
  s.night = ~1.0
  warm = render(s,"warm-glass")
  raise "Rebuilt for lighting" if v.calls != 0
  s.invalidate_geometry
  raise "Day baked into grid" if render(s,"cold-glass") != warm
  v.gain(~0.0)
  night = render(s,"night-direct")
  raise "Lamp did not turn on" if bounce_pixel(warm,93,240)[0]-bounce_pixel(night,93,240)[0] < 15
  s.night = ~0.0
  v.gain(~1.0)
  raise "Stale lamp" if render(s,"day-again") != off
  << "PASS reflected camera, cached lighting transitions and cold rebuild at night"
  s.close
  s = room()
  v = s.irradiance
  v.gain(~1.0)
  # Move the reflector past the original 16 voxel ray limit.
  s.nodes.last.x = -~2.0
  s.nodes.last.y = -~0.2
  near = bounce_pixel(render(s,"short"),320,240)
  raise "First path build" if v.traces != 1 || v.path_bytes != 7077888
  v.extended = true
  stale = false
  begin
    v.path_snapshot
  rescue error
    stale = true
  raise "Old path layout" if !stale
  far = bounce_pixel(render(s,"long"),320,240)
  raise "Reach change" if v.traces != 1 || v.path_bytes != 14155776
  << "Far reflector [near] to [far]"
  raise "Short transfer" if far[0] <= near[0] || v.calls != 0
  v.sunlight = [0,0,0]
  dark = render(s,"unlit")
  v.sky([~0.1,~0.4,~1.6],[~0.05,~0.2,~0.8])
  sky = render(s,"sky")
  raise "Retraced unchanged geometry" if v.traces != 0
  v.iterations(4)
  reused = render(s,"reused")
  raise "Retraced for bounces" if v.traces != 0
  v.reuse_paths = false
  raise "Cached ray mismatch" if render(s,"retraced") != reused || v.traces != 4
  v.reuse_paths = true
  v.iterations(1)
  sunlit = bounce_pixel(sky,320,240)
  raise "Sky missing" if sunlit[2]-bounce_pixel(dark,320,240)[2] < 20 || v.calls != 0
  # Outside the camera footprint, four black walls shield the low sky.
  [-1,1].each ->(side)
    s.mesh.block(side*~2.19,0,0,~0.25,~3.25,~4.5,0x000000ff)
    s.mesh.block(0,0,side*~1.7,~4.5,~3.25,~0.25,0x000000ff)
  s.mesh.upload(2)
  baffle = s.add(2)
  s.invalidate_bounds(baffle.bounds)
  shade = bounce_pixel(render(s,"sky-blocked"),320,240)
  raise "Missing path refresh" if v.traces != 1
  << "Sky [sunlit] to [shade] with offscreen baffles"
  raise "No sky occlusion" if shade[2] >= sunlit[2]-4
  baffle.visible = false
  s.invalidate_bounds(baffle.bounds)
  raise "Sky restoration" if render(s,"sky-return") != sky
  raise "Removed blocker" if v.traces != 1
  # Re-enable the cache after an edit made in the uncached mode. The
  # former path atlas must be rebuilt even without a new surface edit.
  v.reuse_paths = false
  baffle.visible = true
  s.invalidate_bounds(baffle.bounds)
  blocked = render(s,"live-baffle")
  raise "Bypass" if v.using_paths || v.updated_paths != 0
  v.reuse_paths = true
  raise "Cache reactivation" if render(s,"cache-baffle") != blocked || v.updated_paths != v.path_count
  baffle.visible = false
  s.invalidate_bounds(baffle.bounds)
  raise "Projected removal" if render(s,"projected-baffle") != sky || v.updated_paths >= v.path_count
  << "PASS identical cached and live four-bounce lighting, moving sky and partial rebuilds"
  v.sky([0,0,0],[0,0,0])
  raise "Sky persisted" if render(s,"sky-off") != dark
  s.close
  << "PASS distant transport, sky visibility, baffle removal and exact restoration"
  << "PASS offscreen transfer, colored reflectance, cache, mask, transparency, divider, restoration and scene ownership"
ensure
  ccall("w_tu_close")
