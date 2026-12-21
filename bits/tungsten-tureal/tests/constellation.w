use ../demo/player
GC.enable
raise "Device" if !ccall("w_tu_open","Constellation",1920,1080,true)
begin
  player = Meridian:Player.new("assets","demo/shaders")
  begin
    player.constellation
    p = player.orrery.pages
    p.stream(262144)
    quick = argv().include?("--quick")
    selected = [18,74,146,186,222,267,325,401,476]
    bytes = p.buffer_bytes
    540.times ->(i)
      next if quick && i%5 != 0 && !selected.include?(i)
      player.constellation_frame(i)
      raise "Shared budget" if p.placements != 64 || bytes != p.buffer_bytes || p.resident_bytes+p.retained_bytes > bytes
      raise "Missing placement" if p.active_placements != 64
      if i > 0
        source = player.orrery.source_ranges
        actual = player.orrery.index_ranges
        raise "Unexpected submission" if actual < 1 || actual > source || p.packed != (i >= 357)
        raise "No compaction" if i >= 357 && actual >= source
        raise "Unrequested packing" if i < 357 && actual != source
      raise "Unexpected cut mode" if p.per_instance != (i >= 75)
      raise "Cut count" if p.placed_drawn < 64 || p.placed_drawn > p.drawn*64
      raise "Shared mode" if i < 75 && p.placed_triangles != p.triangles*64
      raise "No reduction" if i > 120 && p.placed_triangles >= p.triangles*64
      raise "Mesh cut" if p.covered != p.tree.triangles || p.drawn > (p.limit+1) / 2
      raise "Transfers" if p.uploaded_bytes > 262144 || p.queued_bytes > 524288 || p.hits+p.uploads > 12
      if selected.include?(i)
        << "Frame [i] drawn [p.drawn] shared [p.triangles*64] selected [p.placed_triangles] pending [p.pending] restored [p.restores] uploads [p.uploads] saved [p.avoided_bytes] moving [player.orrery.film.moving] ranges [player.orrery.source_ranges] to [player.orrery.index_ranges]"
        raise "Capture" if !ccall("w_tu_capture","build/stars-[i].png")
      ccall("w_tu_end")
    << "Cache stats [p.index_stats]"
    player.submission_mode
    raise "Multi-draw mode" if p.packed || !p.multidraw
    player.submission_mode
    raise "Individual mode" if p.packed || p.multidraw
    player.submission_mode
    raise "Packed mode" if !p.packed || !p.multidraw
    player.orrery.pendants(false)
    player.orrery.pose(~2.0,12)
    raise "Four copies" if p.active_placements != 4
    player.room(false,false,false,true)
    player.orrery.pose(~0.0,12)
    raise "Anchor only" if p.active_placements != 1 || p.placed_triangles != p.triangles
    raise "Room reset" if player.tour.constellation || p.colors || p.limit != p.capacity
    player.constellation
    raise "Duplicate copies" if p.placements != 64
    ccall("w_tu_begin",0x020912ff)
    player.orrery.draw(~9.0,~0.2,true)
    player.panel
    raise "Panel" if !ccall("w_tu_capture","build/stars-panel.png")
    ccall("w_tu_end")
    << "PASS 64, 4 and 1 placements, [bytes] bytes, flight, detail levels, bounded uploads and room switch"
  ensure
    player.close
ensure
  ccall("w_tu_close")
