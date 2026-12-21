# Compare the two sun integrations and measure the additional cost of
# the lamps. Air samples use pass fences. Whole frames have just one wait.
use ../lib/tureal
use ../demo/rift
use ../demo/tour
GC.enable

-> report(name,samples)
  sorted = samples.sort
  n = sorted.size
  << "[name] [n] median [sorted[(n-1) / 2]] p95 [sorted[(n*95-1) / 100]] max [sorted.last]"

raise "Window" if !ccall("w_tu_open","Beacon profile",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,true)
  tour.beacons
  bridge = Meridian:Rift.new("assets","demo/shaders",lens)
  bridge.beacons(true)
  bridge.fog_bank(false) if !argv().include?("--dense")
  film = bridge.film
  film.world_air.angular_samples(6) if argv().include?("--six")
  film.world_air.angular_samples(26,false) if argv().include?("--pencil")
  film.world_air.follow(nil) if !argv().include?("--follow")
  world = argv().include?("--world")
  multiple = !world && argv().include?("--scatter")
  film.world_split = ~1.0 if !world
  modes = ["March","Grid sun","Grid lamps","Wide lamps","Lamps uncached"]
  modes = ["Single","Order 2","Order 3","Order 4","Order 3 wide"] if multiple
  modes = ["Camera","World open","World covered","Fixed redraw","Fixed reuse"] if world
  air = modes.map ->(name) []
  frames = modes.map ->(name) []
  path = multiple || world ? [0,1,2,3,4] : [0,1,2,4,3]
  reuse = 0
  begin
    hits = 0
    (path+path.reverse).each ->(mode)
      bridge.reuse_sun = multiple || world || mode != 4
      if world
        film.world_split = mode == 0 ? ~1.0 : ~0.0
        film.air_walls = mode != 1
        bridge.lock_aim = mode >= 3
        film.world_air.cached = mode != 3
      elsif multiple
        film.volumetrics(mode == 4 ? 16 : 10,~3.5)
        film.scattering([1,2,3,4,3][mode])
      else
        film.scattering(1)
        film.volumetrics([0,10,10,16,10][mode],mode == 1 ? ~0.0 : ~3.5)
      film.reset_history
      tour.cue(~9.0)
      bridge.stream(321)
      156.times ->(i)
        tour.cue(~9.0+i / ~30.0)
        film.timings = i >= 12 && i < 60 ? [] : nil
        ccall("w_tu_begin",0x020912ff)
        a = ccall("w_tu_time")
        bridge.draw(tour.time,tour.darkness)
        ccall("w_tu_end")
        b = ccall("w_tu_fence_time")
        raise "Unexpected shadow redraw" if i >= 12 && bridge.scene.local_shadows.faces != 0
        if film.timings != nil
          air[mode].push((film.timings[3]-film.timings[2])*1000)
        elsif i >= 60
          hits += 1 if mode == 2 && bridge.scene.sun_cached
          if world
            raise "Moving beams reused" if (mode == 1 || mode == 2 || mode == 3) && film.world_air.reused
            reuse += 1 if mode == 4 && film.world_air.reused
          raise "Unexpected use" if !bridge.reuse_sun && bridge.scene.sun_cached
          frames[mode].push((b-a)*1000)
    << "Reused sun in [hits] of 192 lamp frames"
    << "Reused world volume in [reuse] of 192 fixed-light frames" if world
    modes.each_with_index ->(label,i)
      report(label+" air",air[i])
      report(label+" frame",frames[i])
    if multiple
      film.volumetrics(10,~3.5)
      film.scattering(3)
      film.timings = nil
      tour.cue(~20.5)
      bridge.stream(321)
      held = [[],[]]
      [0,1,1,0].each ->(mode)
        film.reset_history
        108.times ->(i)
          ccall("w_tu_begin",0x020912ff)
          a = ccall("w_tu_time")
          bridge.draw(tour.time,tour.darkness,mode == 1)
          ccall("w_tu_end")
          b = ccall("w_tu_fence_time")
          if i >= 12
            raise "Pause cache" if bridge.redisplayed != (mode == 1)
            held[mode].push((b-a)*1000)
      report("Paused redraw",held[0])
      report("Paused reuse",held[1])
  ensure
    bridge.close
ensure
  ccall("w_tu_close")
