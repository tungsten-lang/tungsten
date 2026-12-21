# Time each stage twice. Serial measurements fence pass boundaries to
# isolate GPU work. Ordinary frames only wait at offscreen presentation.
use ../lib/tureal
use ../demo/orrery
use ../demo/tour
GC.enable

-> report_cost(rows,names)
  peak = rows.sort_by(->(row) row[0]).last
  names.each_with_index ->(name,i)
    v = rows.map(->(row) row[i]).sort
    << "[name] [v[(v.size-1) / 2]] [v[(v.size*95-1) / 100]] [peak[i]]"

-> measure_cost(tower,tour,serial)
  film = tower.film
  scene = tower.scene
  tour.cue(~0.0)
  tower.pose(tour.time,tower.pages.capacity)
  film.reset_history
  rows = []
  128.times ->(i)
    film.timings = serial ? [] : nil
    film.motion_timings = serial ? [] : nil
    scene.depth_timings = serial ? [] : nil
    cpu = ccall("w_tu_thread_time")
    start = ccall("w_tu_time")
    tour.cue(i / ~60.0)
    ccall("w_tu_begin",0x020912ff)
    tower.draw(tour.time,tour.darkness,true)
    ccall("w_tu_end")
    finish = ccall("w_tu_time")
    thread = (ccall("w_tu_thread_time")-cpu)*1000
    ms = (finish-start)*1000
    next if i < 24
    if serial
      stamps = film.timings
      depth = scene.depth_timings
      flow = film.motion_timings[0][2]
      rows.push([ms,thread,(depth[0]-start)*1000,(depth[2]-depth[1])*1000,(stamps[0]-depth[2])*1000,(stamps[1]-stamps[0])*1000,(stamps[2]-stamps[1])*1000,flow,(stamps[4]-stamps[3])*1000-flow,(finish-stamps[4])*1000])
    else
      rows.push([ms,thread,tower.page_ms,scene.shadow_ms,film.mirror_ms,scene.color_ms,film.post_ms,ccall("w_tu_last_wait"),tower.pages.placed_triangles,film.motion_calls])
  << "Synchronized [serial], [rows.size] frames, median p95 slowest_frame"
  if serial
    report_cost(rows,["frame","thread","animation","sun","indirect","mirror","color","motion","resolve","display"])
  else
    report_cost(rows,["frame","thread","pages","sun","mirror","color","post","wait","triangles","replays"])

raise "Device" if !ccall("w_tu_open","Geometry costs",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,false,true,true)
  tour.satellites
  tower = Meridian:Orrery.new("assets","demo/shaders",lens)
  begin
    if argv().size > 0
      tower.pages.index_cache(argv()[0].to_i*1048576)
    tower.satellites(true)
    tower.pendants(true)
    measure_cost(tower,tour,true)
    measure_cost(tower,tour,false)
    << "Cache [tower.pages.index_stats]"
  ensure
    tower.close
ensure
  ccall("w_tu_close")
