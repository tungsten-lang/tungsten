# Measure synchronous page selection, servicing and the presentation
# cut with no other draws in flight. The live reader has separate checks.
use ../lib/tureal
GC.enable

-> profile(count)
  scene = Tureal:Scene.new(960,540,"assets/shaders")
  begin
    eye = Tureal:Lens.new(0,0,4,0,0,0,40)
    start = ccall("w_tu_time")
    p = scene.mesh_pages("build/orrery.tmg",16,count,1).batch
    p.map_uploads = !argv().include?("--separate")
    p.reuse = !argv().include?("--reread")
    << "Pool [count] [p.capacity] [p.buffer_bytes] [(ccall("w_tu_time")-start)*1000]"
    ["Cold","Hold","Turn","Jump","Return"].each_with_index ->(leg,k)
      frames = k == 0 ? 1 : 80
      frames.times ->(i)
        x = k == 3 ? 1 : -1
        eye.look(x,0,~1.8,x,0,0,37)
        p.yaw = k == 2 ? i*~0.015 : ~0.0
        p.timings = []
        a = ccall("w_tu_time")
        p.update(eye,1920,1080,~0.0,k == 0 ? count : 12)
        b = ccall("w_tu_time")
        marks = p.timings
        raise "Incomplete mesh" if marks.size != 2 || p.covered != p.tree.triangles || p.resident > p.capacity || p.resident_bytes > p.buffer_bytes
        raise "Late page" if i == frames-1 && k != 2 && p.pending != 0
        raise "Retained storage" if p.retained_bytes < 0 || p.resident_bytes+p.retained_bytes > p.buffer_bytes
        << "[leg] [count] [i] [(b-a)*1000] [(marks[0]-a)*1000] [(marks[1]-marks[0])*1000] [(b-marks[1])*1000] [p.uploads] [p.uploaded_bytes] [p.evictions] [p.pending] [p.drawn] [p.triangles] [p.resident_bytes] [p.hits] [p.saved_bytes] [p.read_ms] [p.write_ms]"
  ensure
    scene.close

raise "Window" if !ccall("w_tu_open","Mesh flight",960,540,true)
begin
  << "leg slots frame total_ms select_ms service_ms cut_ms uploads bytes evictions pending drawn triangles resident_bytes hits saved_bytes read_ms write_ms"
  [63,383,767].each ->(n) profile(n)
  << "PASS 963 updates"
ensure
  ccall("w_tu_close")
