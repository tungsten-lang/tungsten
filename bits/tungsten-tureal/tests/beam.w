use ../lib/tureal
use ../demo/rift
use ../demo/tour
GC.enable
raise "Window" if !ccall("w_tu_open","Optical transport",1440,810,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,true)
  tour.beacons
  tour.filters = true
  bridge = Meridian:Rift.new("assets","demo/shaders",lens)
  begin
    bridge.beacons(true)
    scene = bridge.scene
    ["screen","outside","straight","caustic","orbit","uncropped","tilt","return","receiver","twins","trace-off","trace","rays","facets","refitted","untraced"].each_with_index ->(name,k)
      bridge.filters([3,4,4,5,6,6,6,5,7,8,9,10,11,11,11,7][k])
      scene.crop_glass = name != "uncropped"
      t = (name == "tilt" || name == "facets") ? ~2.4 : ~0.0
      scene.rays.refit = name != "refitted"
      scene.rays.invalidate if name == "refitted"
      tour.cue(t)
      Meridian:Beacon.detail_camera(lens) if k < 2
      bridge.stream(321)
      bridge.film.reset_history
      9.times ->(i)
        ccall("w_tu_begin",0x020912ff)
        bridge.render(t,tour.darkness)
        if i == 8
          raise "Capture" if !ccall("w_tu_capture","build/beam-"+name+".png")
          << "[name] [scene.transparent] draws, [scene.peel_pixels] pixels, [scene.peel_pixels(true)] copies, [scene.reflection.faces] probe faces"
        ccall("w_tu_end")
    [["screen","outside"],["straight","caustic"],["caustic","orbit"]].each ->(pair)
      raise "No change [pair]" if File.binread("build/beam-"+pair[0]+".png") == File.binread("build/beam-"+pair[1]+".png")
    raise "Missing receiver" if File.binread("build/beam-receiver.png") == File.binread("build/beam-caustic.png")
    raise "Redundant focus updates" if scene.focus_updates > 20
    raise "Weighted crop" if File.binread("build/beam-orbit.png") != File.binread("build/beam-uncropped.png")
    raise "Beam return" if File.binread("build/beam-caustic.png") != File.binread("build/beam-return.png")
    raise "No ray contribution" if File.binread("build/beam-trace-off.png") == File.binread("build/beam-trace.png")
    raise "Refit" if File.binread("build/beam-rays.png") != File.binread("build/beam-refitted.png")
    raise "Ray leak" if scene.rays.triangles != 0 || File.binread("build/beam-untraced.png") != File.binread("build/beam-receiver.png")
    raise "No refit" if scene.rays.refits == 0
    << "PASS [scene.rays.builds] BVH builds, [scene.rays.refits] refits, [scene.focus_updates] projector draws"
    << "PASS probe, caustic, weighted bands, crop and restoration"
  ensure
    bridge.close
ensure
  ccall("w_tu_close")
