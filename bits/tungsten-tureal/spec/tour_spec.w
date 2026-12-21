use ../demo/tour
lens = Tureal:Lens.new(0,2,1,0,0,0,50)
mirror = lens.reflected(~1.5)
raise "reflection" if mirror.y != 1 || mirror.ty != 3 || lens.y != 2 || mirror.fov != 50
raise "involution" if mirror.reflected(~1.5).ty != 0
[[0,0,0,0],[1,0,0,180],[1,0,0,0]].each ->(bad)
  failed = false
  begin
    lens.look(bad[0],0,0,0,1,0,bad[3])
  rescue error
    failed = true
  raise "invalid lens" if !failed
tour = Meridian:Tour.new(lens)
900.times ->(i)
  tour.cue(i / ~30.0)
  raise "under water" if lens.y <= 0 || lens.reflected(0).y >= 0
  raise "flythrough" if lens.z <= 0 || lens.fov < 20 || lens.fov > 88
  raise "night" if tour.darkness < 0 || tour.darkness > 1
tour.cue(~21.0)
raise "twilight" if tour.darkness <= 0 || tour.darkness >= 1
tour.relight
raise "lighting" if tour.darkness != 1
tour.relight
raise "light" if tour.darkness != 0
tour.relight
tour.cue(~29.5)
tour.advance(~0.5)
raise "loop" if tour.time != 0 || tour.darkness != 0
tour.pause
tour.advance(~1.0)
raise "pause" if tour.time != 0
z = lens.z
tour.fly(1,0,-12,0,0,90)
raise "free" if tour.automatic || lens.z >= z || lens.y < ~0.2 || lens.fov != 20
tour.cue(~12.0)
raise "resume" if !tour.automatic
tour.room(true)
tour.advance(23)
raise "Gallery camera" if !tour.gallery || !tour.automatic || tour.darkness != 0 || lens.z < 5
tour.room(true,true)
30.times ->(i)
  tour.cue(i)
  raise "Rear lights crossed lens" if !tour.vault || lens.z >= ~5.4 || lens.tz >= lens.z
tour.room(false)
raise "Reflection study still active" if tour.vault
tour.room(false,false,true)
30.times ->(i)
  tour.cue(i)
  raise "Rift path" if !tour.rift || lens.y < 20 || lens.z <= lens.tz || tour.darkness != 0
tour.beacons
60.times ->(i)
  tour.cue(i / ~2.0)
  raise "Beacon path" if !tour.beacon || tour.silk || lens.y < 11 || lens.z <= lens.tz || tour.darkness < ~0.9
tour.filters = true
tour.valley = true
tour.cue(~0.0)
start = [lens.x,lens.y,lens.z,lens.fov]
60.times ->(i)
  tour.cue(i / ~2.0)
  raise "Valley path" if lens.y < 15 || lens.z < 8 || lens.fov < 45 || lens.z <= lens.tz
tour.cue(~30.0)
raise "Valley loop" if start != [lens.x,lens.y,lens.z,lens.fov]
tour.beacons
raise "Valley reset" if tour.valley
tour.filters = true
60.times ->(i)
  tour.cue(i / ~2.0)
  raise "Glass path" if !tour.beacon || lens.y < 15 || lens.z <= lens.tz
Meridian:Beacon.crosslight(lens,~29.5)
left = lens.x
raise "Crosslight framing" if lens.fov != ~48.0 || lens.z <= lens.tz || left >= lens.tx
Meridian:Beacon.crosslight(lens,~1.5)
raise "Crosslight movement" if lens.x <= lens.tx || lens.x <= left
Meridian:Beacon.planet_camera(lens)
raise "Planet close-up" if lens.tx != -~19.0 || lens.z <= lens.tz || lens.fov != ~31.5
Meridian:Beacon.detail_camera(lens)
raise "Lens comparison" if lens.fov >= 10 || lens.tx >= -~22.0
tour.cue(~0.0)
raise "Lost wide shot" if lens.fov != ~51.0
tour.filters = false
tour.standards
raise "Light rig persisted" if tour.beacon
30.times ->(i)
  tour.cue(i)
  raise "Silk path" if !tour.silk || lens.y < 21 || lens.z < -13 || lens.z <= lens.tz
tour.room(false)
raise "Rift still active" if tour.rift || tour.silk
tour.room(false,false,false,true)
30.times ->(i)
  tour.cue(i)
  raise "Orrery" if !tour.orrery || lens.z <= ~4.5 || lens.z > ~8.4 || lens.y < ~1.3 || tour.darkness != 0
tour.room(false)
raise "Orrery still active" if tour.orrery
tour.room(false,false,false,true,true)
raise "Eclipse start" if tour.darkness != 1 || lens.z < 4
tour.cue(~7.5)
raise "Sunrise" if tour.darkness > ~0.00001
tour.room(false)
raise "Eclipse still active" if tour.eclipse
tour.cue(~26.0)
raise "Hall return" if tour.gallery || tour.darkness != 1 || lens.z < 10
<< "PASS lens, water plane, all camera shots, time, relighting and free movement"
