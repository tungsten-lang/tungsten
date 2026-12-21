use ../lib/tureal
use quality
GC.enable

# Compare primary-view history across changes in the selected cut. The
# shared path must preserve the previous occupants of unchanged slots,
# skip replacements, and exclude geometry invisible in the prior frame.
-> orbit_cut(mode,frames)
  scene = Tureal:Scene.new(720,480,"assets/shaders")
  scene.shadow_quality(512)
  scene.fragment(3,"tools/preview-mesh.fs")
  p = scene.mesh_pages("build/orrery.tmg",16,63,3)
  if mode != 0
    p.batch
    p.multi_draw(mode == 2)
  film = scene.film("assets/shaders")
  film.reflections = true
  film.antialias(true)
  film.direct_velocity = mode != 1
  eye = Tureal:Lens.new(-1,0,~1.8,-1,0,0,37)
  moved = 0
  begin
    22.times ->(i)
      film.velocity(i < 3 ? 1 : 2)
      p.colors = i == 2
      x = i >= 7 && i < 15 ? 1 : -1
      eye.look(x,0,~1.8,x,0,0,37)
      p.yaw = i*~0.018
      p.scale = ~1.04-i*~0.002
      p.place(~0.013*i,0,0)
      p.update(eye,720,480,i == 14 ? ~1.0e8 : ~1.0,i == 0 ? 63 : 5)
      film.reset_history if i == 20
      ccall("w_tu_begin",0x030403ff)
      film.render(i / ~30.0,eye,0,0,~7.0)
      raise "Invalid velocity after cut" if [0,3,14,15,20].include?(i) && film.moving != 0
      raise "Multiple moving submissions" if mode == 2 && film.moving > 1
      moved += 1 if film.moving > 0
      pixels = u8[720*480*4]
      raise "No readback" if !ccall("w_tu_read_rgba",pixels)
      ccall("w_tu_end")
      if mode == 0
        frames.push(pixels)
      else
        raise "History changed in mode [mode] at [i]" if residual(pixels,frames[i],pixels,frames[i],720*480*4,0) != 0
    raise "Missing churn" if p.evictions == 0 || moved < 8
  ensure
    scene.close

raise "Window" if !ccall("w_tu_open","Cluster streaming",720,480,true)
begin
  s = Tureal:Scene.new(720,480,"assets/shaders")
  s.shadow_quality(512)
  p = s.mesh_pages("build/orrery.tmg",16,63,1)
  raise "Premature data" if p.reads != 0 || p.tree.triangles != 196608 || p.tree.count != 1023
  eye = Tureal:Lens.new(-1,0,~1.8,-1,0,0,37)
  4.times ->(k)
    eye.look(1,0,~1.8,1,0,0,37) if k == 1
    eye.look(-1,0,~1.8,-1,0,0,37) if k == 2
    14.times ->(i)
      p.update(eye,720,480,k == 3 ? ~1.0e8 : ~1.0,5)
      raise "Budget" if p.uploads > 5 || p.resident > 63
      raise "Coverage" if p.covered != 196608 || p.triangles == 0
      raise "First cut" if k == 0 && i == 0 && p.drawn != 3
    raise "Did not settle" if p.pending != 0 || p.uploads != 0
    << "Pass [k], [p.drawn] clusters, [p.triangles] triangles, [p.evictions] evictions"
    ccall("w_tu_begin",0x030403ff)
    s.depth(0,0,~7.0,true,true)
    s.view(~0.0,eye)
    raise "Not submitted" if s.submitted == 0
    raise "Capture" if !ccall("w_tu_capture","build/cluster-[k].png")
    ccall("w_tu_end")
  raise "Streaming inactive" if p.evictions == 0 || p.drawn != 1
  ref = File.binread("build/cluster-0.png")
  raise "Changed after eviction" if File.binread("build/cluster-2.png") != ref
  raise "Unchanged coarse image" if File.binread("build/cluster-3.png") == ref
  s.close
  << "PASS complete cluster cuts, camera jumps, bounded streaming, replacement and restoration"
  s = Tureal:Scene.new(720,480,"assets/shaders")
  s.shadow_quality(512)
  p = s.mesh_pages("build/orrery.tmg",16,63,1)
  p.batch
  << "Reserved [p.buffer_bytes] GPU bytes"
  rejected = false
  begin
    p.stream(p.tree.max_page-1)
  rescue err
    rejected = true
  raise "Impossible byte limit" if !rejected
  p.stream(131072)
  peak = 0
  4.times ->(k)
    x = k == 1 ? 1 : -1
    eye.look(x,0,~1.8,x,0,0,37)
    start = ccall("w_tu_time")
    frames = 0
    while true
      p.update(eye,720,480,k == 3 ? ~1.0e8 : ~1.0,5)
      frames += 1
      peak = p.uploaded_bytes if p.uploaded_bytes > peak
      raise "Over budget" if p.uploads > 5 || p.uploaded_bytes > 131072 || p.queued_bytes > 262144 || p.queued > 32
      raise "Partial stream" if p.resident > 63 || p.covered != 196608
      if k == 0 && frames == 1
        raise "Cold cache" if p.uploads != 0 || p.drawn != 1 || p.queued < 1
      break if p.pending == 0 && p.queued == 0
      raise "Worker stalled" if ccall("w_tu_time")-start > 10
    ccall("w_tu_begin",0x030403ff)
    s.depth(0,0,~7.0,true,true)
    s.view(~0.0,eye)
    raise "Stream capture" if !ccall("w_tu_capture","build/streamed-[k].png")
    ccall("w_tu_end")
    raise "Async changed image" if File.binread("build/streamed-[k].png") != File.binread("build/cluster-[k].png")
  << "Async peak [peak] bytes, [p.resident_bytes] resident bytes, [p.evictions] evictions"
  s.close
  frames = []
  3.times ->(mode) orbit_cut(mode,frames)
  << "PASS 22 identical color and velocity frames across cut changes, camera jumps, scale, rotation, replacement and reset"
  # Discard queued work after an abrupt cut, then close with IO pending.
  s = Tureal:Scene.new(720,480,"assets/shaders")
  p = s.mesh_pages("build/orrery.tmg",16,63,1).batch.stream(524288)
  p.update(eye,720,480,~1.0,5)
  start = ccall("w_tu_time")
  while p.queued > 0
    p.update(eye,720,480,~1.0e8,5)
    raise "Stale upload" if p.resident != 1 || p.uploads != 0
    raise "Cancellation stalled" if ccall("w_tu_time")-start > 10
  raise "No stale requests" if p.discarded == 0
  p.update(eye,720,480,~1.0,5)
  s.close
  << "PASS asynchronous page reads, byte limits, stale requests, identical pixels and reader teardown"
  # A missing payload must propagate an error to the render thread.
  # The previous resident cut must still be usable without that file.
  temp = "build/pages-"+Random.uuid.to_s+".tmg"
  begin
    File.open(temp,"wb") ->(file) file.write(File.binread("build/orrery.tmg"))
    s = Tureal:Scene.new(720,480,"assets/shaders")
    p = s.mesh_pages(temp,16,7,1).batch.stream(262144)
    File.open(temp,"wb") ->(file) file.write("TMG1")
    failed = false
    start = ccall("w_tu_time")
    while !failed
      raise "Failed read stalled" if ccall("w_tu_time")-start > 10
      begin
        p.update(eye,720,480,~1.0,5)
      rescue err
        failed = err.to_s.include?("Cannot stream cluster")
        raise err if !failed
    p.update(eye,720,480,~1.0e8,5)
    raise "Damaged root" if p.resident != 1 || p.drawn != 1 || p.covered != 196608
    s.close
    << "PASS truncated payload reported with root coverage retained"
  ensure
    File.delete(temp) if File.file?(temp)
ensure
  ccall("w_tu_close")
