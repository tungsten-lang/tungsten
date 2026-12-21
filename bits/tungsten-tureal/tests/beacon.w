use ../lib/tureal
use ../demo/rift
use ../demo/tour
GC.enable

-> snap(rift,tour,tag,t)
  tour.cue(t)
  rift.stream(321)
  film = rift.film
  film.reset_history
  9.times ->(i)
    ccall("w_tu_begin",0x020912ff)
    rift.render(t,tour.darkness)
    if i == 8
      raise "Capture failed" if !ccall("w_tu_capture","build/beacon-[tag].png")
    ccall("w_tu_end")

raise "Window" if !ccall("w_tu_open","Beacon",1440,810,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,true)
  bridge = Meridian:Rift.new("assets","demo/shaders",lens)
  film = bridge.film
  begin
    bridge.alpenglow(true)
    snap(bridge,tour,"rift",~3.0)
    tour.cue(~15.0)
    bridge.stream(321)
    snap(bridge,tour,"roundtrip",~3.0)
    tour.beacons
    bridge.beacons(true)
    scene = bridge.scene
    # Alternate cameras and move the spot cones through a full orbit.
    # A changed page cut must refresh the map, even with no uploads.
    60.times ->(i)
      rev = bridge.pages.cut_revision
      tour.cue(i / ~2.0)
      ccall("w_tu_begin",0x020912ff)
      bridge.draw(tour.time,tour.darkness)
      ccall("w_tu_end")
      raise "Stale sun" if scene.sun_cached && rev != bridge.pages.cut_revision
    snap(bridge,tour,"full",~12.0)
    world = film.world_air
    raise "Transport volume" if film.air_orders != 3 || world.blocked == 0 || !world.reused
    raise "Volume did not follow the camera" if world.shifts < 12 || world.bakes >= world.shifts
    << "[world.shifts] world shifts with [world.bakes] static bakes"
    << "[world.blocked] partially or fully covered links"
    raise "No reuse" if !scene.sun_cached || scene.shadow_calls != 0 || scene.local_shadows.faces != 0
    11.times ->(i)
      ccall("w_tu_begin",0x020912ff)
      bridge.draw(tour.time,tour.darkness,true)
      raise "Wrong pause boundary" if bridge.redisplayed != (i >= 9)
      if i == 10
        raise "Paused readback" if !ccall("w_tu_capture","build/beacon-pause.png")
      ccall("w_tu_end")
    raise "Paused frame changed" if File.binread("build/beacon-full.png") != File.binread("build/beacon-pause.png")
    film.bloom = false
    ccall("w_tu_begin",0x020912ff)
    bridge.draw(tour.time,tour.darkness,true)
    ccall("w_tu_end")
    raise "Stale bloom" if bridge.redisplayed
    film.bloom = true
    film.scattering(1)
    raise "Temporal history survived a change of orders" if film.samples != 0
    snap(bridge,tour,"single",~12.0)
    film.scattering(3)
    film.scatter_only = true
    snap(bridge,tour,"indirect",~12.0)
    film.scatter_only = false
    film.scatter_split = ~1.0
    snap(bridge,tour,"bypass",~12.0)
    raise "Single view" if File.binread("build/beacon-bypass.png") != File.binread("build/beacon-single.png")
    film.scatter_split = ~0.0
    film.world_split = ~1.0
    snap(bridge,tour,"camera",~12.0)
    raise "Camera fallback grid" if film.scatter_width != 48 || film.scatter_height != 27
    film.world_split = ~0.5
    snap(bridge,tour,"compare",~12.0)
    film.world_split = ~0.0
    film.air_walls = false
    snap(bridge,tour,"open",~12.0)
    film.air_walls = true
    bridge.reuse_sun = false
    snap(bridge,tour,"uncached",~12.0)
    raise "Forced refresh" if scene.sun_cached || scene.shadow_calls == 0
    raise "Changed sun image" if File.binread("build/beacon-full.png") != File.binread("build/beacon-uncached.png")
    bridge.reuse_sun = true
    film.volumetrics(10,~0.0)
    snap(bridge,tour,"sun",~12.0)
    film.volumetrics(0)
    snap(bridge,tour,"reference",~12.0)
    film.volumetrics(10,~3.5)
    bridge.scene.local_shadows.resolution(0)
    snap(bridge,tour,"unshadowed",~12.0)
    bridge.scene.local_shadows.resolution(256)
    snap(bridge,tour,"restored",~12.0)
    # The directional map belongs to the context. A second scene may
    # replace its contents without changing its resolution.
    other = Tureal:Scene.new(1440,810,"assets/shaders")
    other.shadow_quality(4096)
    begin
      ccall("w_tu_begin",0x020912ff)
      other.depth(0,0,~10.0)
      bridge.render(tour.time,tour.darkness)
      ccall("w_tu_end")
      raise "Other scene's map reused" if scene.sun_cached
      raise "Other scene's fog reused" if world.reused
    ensure
      other.close
    film.render_scale(67)
    snap(bridge,tour,"scaled",~12.0)
    raise "Rounded grid" if film.air_width != 97 || film.air_height != 55
    film.world_split = ~1.0
    snap(bridge,tour,"scaled-camera",~12.0)
    raise "Rounded transport" if film.scatter_width != 33 || film.scatter_height != 19
    film.world_split = ~0.0
    film.render_scale(100)
    snap(bridge,tour,"native",~12.0)
    raise "Scaled history" if File.binread("build/beacon-native.png") != File.binread("build/beacon-full.png")
    snap(bridge,tour,"harbor",~20.5)
    film.world_split = ~1.0
    snap(bridge,tour,"outside-off",~20.5)
    bridge.signal(true,false)
    snap(bridge,tour,"outside-on",~20.5)
    film.world_split = ~0.0
    snap(bridge,tour,"signal",~20.5)
    baked = world.bakes
    bridge.shutter(~0.6)
    snap(bridge,tour,"partial",~20.5)
    bridge.signal(true,true)
    snap(bridge,tour,"shut",~20.5)
    partial = File.binread("build/beacon-partial.png")
    raise "Missing intermediate shutter" if partial == File.binread("build/beacon-signal.png") || partial == File.binread("build/beacon-shut.png")
    raise "Shutter rebaked static geometry" if world.bakes != baked
    film.world_split = ~1.0
    snap(bridge,tour,"outside-closed",~20.5)
    camera = File.binread("build/beacon-outside-off.png")
    raise "Lamp reached the camera directly" if camera != File.binread("build/beacon-outside-on.png")
    raise "Gate entered the view" if camera != File.binread("build/beacon-outside-closed.png")
    signal = File.binread("build/beacon-signal.png")
    raise "No off-camera response" if signal == File.binread("build/beacon-harbor.png")
    raise "Gate ineffective" if signal == File.binread("build/beacon-shut.png")
    film.world_split = ~0.0
    bridge.signal(false,false)
    snap(bridge,tour,"harbor-return",~20.5)
    raise "Gate restoration" if File.binread("build/beacon-harbor.png") != File.binread("build/beacon-harbor-return.png")
    world.padded = false
    snap(bridge,tour,"exact",~20.5)
    raise "Cropped field changed output" if File.binread("build/beacon-harbor.png") != File.binread("build/beacon-exact.png")
    world.padded = true
    << "PASS off-camera lamp and shutter, identical camera-only captures, restored world field"
    raise "Expected fine directions" if world.directions != 26
    world.angular_samples(6)
    snap(bridge,tour,"six",~20.5)
    raise "No angular difference" if File.binread("build/beacon-six.png") == File.binread("build/beacon-harbor.png")
    world.angular_samples(26)
    # Move, pause and remove a weighted mesh. Compare the raw light
    # atlas and the film after a full shadow and air refresh at each pose.
    previous = nil
    [~0.0,~0.37,~1.19,~1.74,nil].each_with_index ->(phase,k)
      bridge.cloth(phase)
      snap(bridge,tour,"cloth",~20.5)
      raise "Static pose did not settle" if !world.reused || !scene.sun_cached || scene.local_shadows.faces != 0
      covered = world.blocked
      raise "No change in fabric coverage" if covered == previous
      previous = covered
      atlas = scene.local_shadows.snapshot
      scene.invalidate_geometry
      world.cached = false
      snap(bridge,tour,"force",~20.5)
      world.cached = true
      raise "Face cache [k]" if scene.local_shadows.snapshot != atlas
      raise "Full refresh [k]" if File.binread("build/beacon-cloth.png") != File.binread("build/beacon-force.png")
    raise "Cloth restoration" if File.binread("build/beacon-cloth.png") != File.binread("build/beacon-harbor.png")
    << "PASS angular comparison, four fabric poses, full shadow atlas, film and exact removal"
    bridge.cloth(~1.19)
    snap(bridge,tour,"solid",~20.5)
    atlas = scene.local_shadows.snapshot
    solid = world.blocked
    world.gpu_skins = false
    snap(bridge,tour,"cpu",~20.5)
    raise "GPU pose coverage" if solid != world.blocked || File.binread("build/beacon-solid.png") != File.binread("build/beacon-cpu.png")
    world.gpu_skins = true
    bridge.cutout(true)
    snap(bridge,tour,"lace",~20.5)
    masked = world.blocked
    raise "Silk cutout" if masked >= solid || scene.local_shadows.snapshot == atlas
    calls = world.gpu_draws
    snap(bridge,tour,"held-lace",~20.5)
    raise "Rebuilt the held pose" if world.gpu_draws != calls || !world.reused
    scene.invalidate_geometry
    world.cached = false
    snap(bridge,tour,"refreshed-lace",~20.5)
    world.cached = true
    raise "Cutout shadow reuse" if File.binread("build/beacon-lace.png") != File.binread("build/beacon-refreshed-lace.png")
    bridge.sheer(~0.85)
    snap(bridge,tour,"damask",~20.5)
    dense = scene.local_shadows.snapshot
    raise "No blend shadow" if dense == atlas
    bridge.sheer(~0.35)
    snap(bridge,tour,"sheer",~20.5)
    thin = scene.local_shadows.snapshot
    raise "Stale lamp opacity" if thin == dense
    raise "Stale film opacity" if File.binread("build/beacon-damask.png") == File.binread("build/beacon-sheer.png")
    scene.invalidate_geometry
    world.cached = false
    snap(bridge,tour,"transparent-refresh",~20.5)
    world.cached = true
    raise "Damask refresh" if scene.local_shadows.snapshot != thin ||
      File.binread("build/beacon-sheer.png") != File.binread("build/beacon-transparent-refresh.png")
    << "PASS animated damask, opacity invalidation and exact forced refresh"
    bridge.cutout(false)
    snap(bridge,tour,"solid-return",~20.5)
    raise "Solid return" if scene.local_shadows.snapshot != atlas || File.binread("build/beacon-solid-return.png") != File.binread("build/beacon-solid.png")
    bridge.cloth(nil)
    tour.filters = true
    bridge.filters(1)
    snap(bridge,tour,"clear-glass",~0.0)
    bridge.filters(2)
    snap(bridge,tour,"tinted",~0.0)
    bridge.filters(3)
    snap(bridge,tour,"prism",~0.0)
    snap(bridge,tour,"angled",~2.3)
    snap(bridge,tour,"far",~24.0)
    scene.crop_glass = false
    snap(bridge,tour,"prism-full",~0.0)
    scene.crop_glass = true
    glass = File.binread("build/beacon-prism.png")
    raise "Glass crop" if glass != File.binread("build/beacon-prism-full.png")
    raise "Filter unchanged" if File.binread("build/beacon-clear-glass.png") == File.binread("build/beacon-tinted.png")
    raise "Refraction unchanged" if glass == File.binread("build/beacon-tinted.png")
    tour.filters = false
    bridge.filters(0)
    << "PASS filters, refraction and exact glass crop"
    << "PASS CPU and GPU pose match, [solid] solid vs [masked] cutout links, restoration and paused reuse"
    tour.room(false,false,true)
    bridge.beacons(false)
    raise "Orders persisted" if film.air_orders != 1
    snap(bridge,tour,"return",~3.0)
    raise "Camera return" if File.binread("build/beacon-rift.png") != File.binread("build/beacon-roundtrip.png")
    raise "Stale light" if File.binread("build/beacon-rift.png") != File.binread("build/beacon-return.png")
    image = File.binread("build/beacon-full.png")
    raise "Restoration" if image != File.binread("build/beacon-restored.png")
    ["sun","unshadowed","reference","single","indirect","camera","open","compare"].each ->(label)
      raise "Missing [label] difference" if image == File.binread("build/beacon-[label].png")
    << "PASS multiple scattering, paused reuse, local shadows, camera cut, scale and room restoration"
  ensure
    bridge.close
ensure
  ccall("w_tu_close")
