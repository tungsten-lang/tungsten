use ../lib/tureal
GC.enable

raise "Window" if !ccall("w_tu_open","Terrain pages",720,480,true)
begin
  scene = Tureal:Scene.new(720,480,"assets/shaders")
  scene.shadow_quality(512)
  pages = scene.terrain_pages("build/basin.tvg",32,321,1,256,60)
  stride = 1217*36
  indices = 2304*3*2
  failed = false
  begin
    pages.batch(stride+indices-1)
  rescue error
    failed = true
  raise "Insufficient space accepted" if !failed || pages.buffer_bytes != 0
  pages.batch(98*stride+indices-1)
  raise "Buffer budget" if pages.capacity != 97 || pages.buffer_bytes != 97*stride+indices
  lens = Tureal:Lens.new(-55,62,45,-41,15,-24,55)
  raise "Directory" if pages.count != 5461 || pages.source_triangles != 8388608 || pages.reads != 0
  3.times ->(k)
    if k == 1
      lens.look(76,66,-80,70,23,-30,51)
    elsif k == 2
      lens.look(-55,62,45,-41,15,-24,55)
    18.times ->(i)
      pages.update(lens,720,480,~0.5,7)
      raise "Capacity" if pages.uploads > 7 || pages.resident > 97 || pages.area != 4096
      raise "Incomplete cut" if (pages.drawn-1)%3 != 0
      ccall("w_tu_begin",0x88cceeFF)
      scene.depth(0,0,~300.0,true,true)
      scene.view(~0.0,lens)
      raise "Expected one submission" if scene.calls != 1 || scene.shadow_calls != 1
      raise "Page triangle accounting" if scene.submitted%2304 != 0 || scene.submitted > pages.drawn*2304
      if i == 17
        raise "Unsettled" if pages.pending != 0 || pages.uploads != 0
        raise "Blank view" if scene.submitted == 0
        scene.nodes.each ->(n)
          if n.visible
            b = n.bounds
            raise "Invalid page bounds [b]" if b[0] < -128 || b[1] < -1 || b[2] < -128 || b[3] > 128 || b[4] > 60 || b[5] > 128
        raise "Capture" if !ccall("w_tu_capture","build/pages-[k].png")
        << "[k] resident [pages.resident], drawn [pages.drawn], level [pages.finest], read [pages.reads], evicted [pages.evictions]"
      ccall("w_tu_end")
  [[0,0],[-1],[97]].each ->(bad)
    failed = false
    begin
      scene.mesh.terrain_cut(32,bad)
    rescue err
      failed = true
    raise "Accepted invalid submission" if !failed
  raise "No eviction" if pages.evictions == 0
  raise "Lost pages" if File.binread("build/pages-0.png") != File.binread("build/pages-2.png")
  raise "No camera response" if File.binread("build/pages-0.png") == File.binread("build/pages-1.png")
  lens.look(-~54.9999,62,45,-41,15,-24,55)
  pages.update(lens,720,480,~0.5,7)
  raise "Unchanged selection rebuilt" if pages.reused_cuts == 0 || pages.uploads != 0
  # A deliberately exhausted time allowance must still admit one page
  # and preserve coverage during every intermediate frame.
  lens.look(76,66,-80,70,23,-30,51)
  pages.update(lens,720,480,~0.5,7,~0.000001)
  raise "Upload limit" if pages.deferrals == 0 || pages.uploads != 1 || pages.pending == 0
  97.times ->(step)
    pages.update(lens,720,480,~0.5,7,~0.000001)
    raise "Paced cut has holes" if pages.area != 4096
  raise "Paced starvation" if pages.pending != 0 || pages.uploads != 0
  ccall("w_tu_begin",0x88cceeFF)
  scene.depth(0,0,~300.0,true,true)
  scene.view(~0.0,lens)
  raise "Paced capture" if !ccall("w_tu_capture","build/pages-paced.png")
  ccall("w_tu_end")
  raise "Paced image mismatch" if File.binread("build/pages-paced.png") != File.binread("build/pages-1.png")
  << "PASS identical page reuse, exhausted deadlines, full coverage and exact settled image"
  # Reusing this scene slot must retire the pooled VAO, VBO and index
  # pattern. A subsequent stale page write cannot replace the new mesh.
  scene.mesh.block(0,0,0,1,1,1,0xffffffff)
  scene.mesh.upload(32)
  failed = false
  begin
    scene.mesh.page_cut(32,u8[97])
  rescue error
    failed = true
  raise "Replaced terrain buffer remained live" if !failed
  box = scene.nodes.first.bounds
  raise "Replacement bounds [box]" if box != [-~0.5,~0.0,-~0.5,~0.5,~1.0,~0.5]
  scene.close
  << "PASS page budgets, cold coverage, camera teleport, eviction and restoration"
ensure
  ccall("w_tu_close")
