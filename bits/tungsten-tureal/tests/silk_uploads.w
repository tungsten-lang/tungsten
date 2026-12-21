# The sun sees both standards. Each close-up culls one for the main
# camera, switching the same mesh from an instanced to a single draw.
use ../lib/tureal
use ../demo/rift
use ../demo/tour
use velocity_error
GC.enable

-> basin(n)
  lens = Tureal:Lens.new(0,~2.6,~19.2,0,~4.75,0,~45.0)
  tour = Meridian:Tour.new(lens)
  area = Meridian:Rift.new("assets","demo/shaders",lens)
  area.scene.reserve_instances(n)
  tour.room(false,false,true)
  tour.standards
  area.alpenglow(true)
  area.banners(true)
  area.film.antialias(true)
  area.film.velocity(1)
  area.film.batch_velocity = n != 0 || !argv().include?("--velocity")
  [tour,area]

-> planes(pair,t,j)
  tour = pair[0]
  area = pair[1]
  if j == 0
    tour.cue(t)
    area.stream(321)
    area.film.reset_history
  ccall("w_tu_begin",0x020912ff)
  area.draw(t+(j-8) / ~30.0,tour.darkness)
  ccall("w_tu_end")
  area.film.view_snapshot

raise "Window" if !ccall("w_tu_open","Silk",1920,1080,true)
begin
  peaks = i64[4]
  changed = 0
  base = basin(0)
  fast = basin(8192)
  [~0.0,~22.5,~7.5].each ->(t)
    9.times ->(j)
      a = planes(base,t,j)
      b = planes(fast,t,j)
      raise "Missing planes" if a.include?(nil) || a.size != b.size
      a.each_with_index ->(data,k)
        if data != b[k]
          raise "Difference [t] sample [j] plane [k]" if k != 3 || !argv().include?("--velocity")
          changed += velocity_diff(data,b[k],1920,1080,peaks)
  raise "Cloth coverage" if peaks[3] != 0
  check_velocity(peaks,changed) if argv().include?("--velocity")
  raise "No list hits" if fast[1].scene.instance_stats[2] == 0
  << "PASS Silk, wide and both close-ups match sun, reflection, camera and motion over 27 frames"
  base[1].close
  fast[1].close
ensure
  ccall("w_tu_close")
