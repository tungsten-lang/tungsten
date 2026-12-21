use ../lib/reflection
probe = Tureal:Reflection.new(0)
raise "Default capture" if probe.enabled || probe.cached || probe.faces != 0
eye = [1,2,3]
box = [-1,0,-2,3,4,5]
probe.room(eye,box,512)
eye[0] = 0
box[1] = -1
raise "Mutable parameters" if probe.origin[0] != 1 || probe.bounds[1] != 0
raise "Settings" if probe.pixels != 512 || !probe.enabled
[[[4,2,3],box,128],[eye,box,0],[eye,box,300],[eye,[0,1,2],64],[[0,1],box,256]].each ->(bad)
  failed = false
  begin
    probe.room(bad[0],bad[1],bad[2])
  rescue error
    failed = true
  raise "Invalid probe accepted" if !failed
  raise "Invalid room changed live settings" if probe.pixels != 512 || probe.origin[0] != 1
<< "PASS probe bounds, resolution, defaults and parameter ownership"
