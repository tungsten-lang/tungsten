# The secondary placement alone is on camera. It must drive the same
# selection, depth, velocity and color as a primary at that transform.
use ../lib/tureal
GC.enable

-> route(shared,async)
  s = Tureal:Scene.new(640,400,"assets/shaders")
  begin
    s.shadow_quality(512)
    s.fragment(3,"tools/preview-mesh.fs")
    p = s.mesh_pages("build/orrery.tmg",16,63,3).batch
    p.index_cache(524288) if shared
    p.map_uploads = shared
    p.reuse = shared
    p.stream(131072) if async
    target = p
    if shared
      p.place(1000,0,0)
      target = p.instance(0,0,0)
    eye = Tureal:Lens.new(-1,0,~1.8,-1,0,0,37)
    film = s.film("assets/shaders")
    film.reflections = true
    film.antialias(true)
    images = []
    [0,1,0,1,0].each_with_index ->(side,k)
      x = side == 1 ? 1 : -1
      eye.look(x,0,~1.8,x,0,0,37)
      film.reset_history
      target.scale = ~1.0
      target.yaw = ~0.0
      target.place(0,0,0)
      start = ccall("w_tu_time")
      while true
        p.update(eye,640,400,~1.0,5)
        raise "Budget" if p.hits+p.uploads > 5 || p.queued > 32 || p.queued_bytes > 262144
        raise "Transfer" if async && p.uploaded_bytes > 131072
        raise "Storage" if p.retained_bytes < 0 || p.resident_bytes+p.retained_bytes > p.buffer_bytes
        raise "Missing region" if p.covered != 196608
        break if p.pending == 0 && p.queued == 0
        raise "Worker timeout" if ccall("w_tu_time")-start > 10
      raise "Invisible anchor" if p.drawn != 32
      3.times ->(i)
        target.place(i*~0.005,0,0)
        target.yaw = ~0.0003*i
        target.scale = ~1.0-i*~0.0001
        p.update(eye,640,400,~1.0,5)
        ccall("w_tu_begin",0x020912ff)
        film.render(i / ~30.0,eye,0,0,~7.0)
        image = u8[640*400*4]
        raise "Missing image" if !ccall("w_tu_read_rgba",image)
        raise "Motion history" if film.moving != (i == 0 ? 0 : 1)
        # Include both pre-display HDR and the complete velocity plane.
        images.push([p.drawn,p.triangles,s.submitted,s.casters,image,film.view_snapshot])
        ccall("w_tu_end")
    if shared
      target.visible = false
      p.update(eye,640,400,~1.0,5)
      raise "Hidden placement still selected" if p.drawn != 1
      target.visible = true
      p.detail_limit(7)
      p.update(eye,640,400,~1.0,7)
      raise "Limit" if p.drawn > 4 || p.covered != p.tree.triangles
      stats = p.index_stats
      raise "No reuse after evictions" if stats[0] <= stats[1] || stats[2] < 1 || stats[5] < 1 || stats[6] != 0
      << "Index cache [stats]"
      raise "No retained pages" if p.restores == 0 || p.avoided_bytes == 0
    << "Shared [shared] async [async] reads [p.reads] restored [p.restores] avoided [p.avoided_bytes]"
    images
  ensure
    s.close

# The stored displacement points to the previous frame. Both copies
# move inward. A reused object transform would give them the same sign.
-> moving_pixels(flow,start) (u8[] i64) i64
  n = 0 ## i64
  y = 0 ## i64
  while y < 400
    x = start
    while x < start+320
      pos = 8*(640*y+x)
      if flow[pos+7] != 0
        return -1 if (flow[pos+1] >= 128) != (start == 0)
        n += 1
      x += 1
    y += 1
  n

-> twins
  scene = Tureal:Scene.new(640,400,"assets/shaders")
  begin
    scene.shadow_quality(512)
    scene.fragment(3,"tools/preview-mesh.fs")
    p = scene.mesh_pages("build/orrery.tmg",16,63,3).batch
    p.scale = ~0.45
    right = p.instance(~1.1,0,0,~0.45)
    eye = Tureal:Lens.new(0,0,4,0,0,0,45)
    film = scene.film("assets/shaders")
    film.antialias(true)
    3.times ->(i)
      x = ~1.1-~0.035*i
      p.place(-x,0,0)
      right.x = x
      right.visible = i < 2
      p.update(eye,640,400,~0.0,63)
      ccall("w_tu_begin",0x020912ff)
      film.render(i / ~30.0,eye,0,0,~7.0)
      if i > 0
        flow = film.view_snapshot[3]
        a = moving_pixels(flow,0)
        b = moving_pixels(flow,320)
        << "Moving samples [i] left [a] right [b]"
        raise "Shared velocity" if a < 500 || (i == 1 ? b < 500 : b != 0) || film.moving != 3-i
      ccall("w_tu_end")
  ensure
    scene.close

# When culling is disabled every pass must account for exactly the
# selected triangles. Visibility changes compact rows independently
# of motion IDs. New detail must never trigger its own page transfers.
-> mixed_scales
  scene = Tureal:Scene.new(640,400,"assets/shaders")
  begin
    scene.shadow_quality(512)
    scene.culling = false
    scene.fragment(3,"tools/preview-mesh.fs")
    p = scene.mesh_pages("build/orrery.tmg",16,63,3).batch
    middle = p.instance(2,0,0,~0.21)
    far = p.instance(-2,0,0,~0.056)
    eye = Tureal:Lens.new(0,0,4,0,0,0,45)
    film = scene.film("assets/shaders")
    film.reflections = true
    film.antialias(true)
    selected = 0
    16.times ->(i)
      middle.visible = i != 11 && i != 12
      far.visible = i != 12
      p.per_instance = i != 9 && i != 13
      p.detail_guard = i == 14 ? ~4.0 : ~1.0
      p.colors = i == 7
      p.update(eye,640,400,~1.0,8)
      n = i == 12 ? 1 : (i == 11 ? 2 : 3)
      raise "Active rows" if p.active_placements != n
      raise "Row compaction" if far.visible && far.page_row != (p.per_instance ? n-1 : 0)
      raise "Unexpected transfer" if p.uploads+p.hits > 8 || (i >= 8 && p.uploads+p.hits != 0)
      raise "Incomplete primary" if p.primary_triangles != p.triangles
      raise "Shared count" if !p.per_instance && p.placed_triangles != p.triangles*n
      if i == 8
        selected = p.placed_triangles
        raise "No savings" if selected >= 3*p.triangles
      raise "Stale row" if [10,15].include?(i) && p.placed_triangles != selected
      raise "Detail guard" if i == 14 && p.placed_triangles < selected
      ccall("w_tu_begin",0x020912ff)
      film.render(i / ~30.0,eye,0,0,~7.0)
      raise "Wrong triangle count" if scene.submitted != p.placed_triangles || scene.casters != p.placed_triangles || film.reflected != p.placed_triangles
      ccall("w_tu_end")
  ensure
    scene.close

raise "Device" if !ccall("w_tu_open","Shared mesh",640,400,true)
begin
  mixed_scales()
  << "PASS complete cuts during partial uploads, shared fallback, compacted rows and all three passes"
  twins()
  << "PASS opposite per-placement motion and hidden copy"
  [false,true].each ->(async)
    a = route(false,async)
    b = route(true,async)
    a.each_with_index ->(frame,i)
      frame.each_with_index ->(value,j)
        raise "Frame [i] field [j] changed" if value != b[i][j]
  << "PASS secondary placement drives the same 30 frames, including shadow, mirror, camera and motion"
ensure
  ccall("w_tu_close")
