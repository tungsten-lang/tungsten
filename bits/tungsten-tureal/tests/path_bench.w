# Compare the same partial surface captures with full and projected
# first-hit updates. Only the ray-cache update policy changes.
use ../game/app
use ../demo/orrery
use ../demo/tour
GC.enable

-> measure(label,field,&)
  samples = [[],[]]
  stages = [[[],[],[],[]],[[],[],[],[]]]
  images = []
  caches = []
  touched = [0,0]
  [0,1,1,0].each_with_index ->(mode,block)
    field.local_updates = mode == 1
    56.times ->(j)
      step = j%2
      # Collect stage costs separately. Remove the fences and leave four
      # warmup frames before measuring end-to-end latency.
      ticks = j >= 2 && j < 12 ? [] : nil
      field.timings = ticks
      start = ccall("w_tu_time")
      yield step
      if block < 2 && j < 2
        path = "build/path-[label]-[step]-[mode].png"
        raise "Capture" if !ccall("w_tu_capture",path)
        bytes = field.path_snapshot
        pixels = File.binread(path)
        if mode == 0
          images.push(pixels)
          caches.push(bytes)
        else
          raise "Path mismatch [label] [step]" if bytes != caches[step]
          raise "Image mismatch [label] [step]" if pixels != images[step]
          touched[step] = field.updated_paths
      ccall("w_tu_end")
      elapsed = (ccall("w_tu_time")-start)*1000
      raise "No edit" if field.traces != 1 || field.voxels <= 0 || field.voxels >= 221184
      if mode == 1
        raise "No reduction" if field.updated_paths != touched[step] || field.updated_paths >= field.path_count || field.updated_paths < 1
      else
        raise "Incomplete reference" if field.updated_paths != field.path_count
      if ticks != nil
        raise "Timing coverage" if ticks.size != 5
        4.times ->(k) stages[mode][k].push((ticks[k+1]-ticks[k])*1000)
      samples[mode].push(elapsed) if j >= 16
  raise "Unchanged lighting" if caches[0] == caches[1] || images[0] == images[1]
  << "PASS [label] [touched[0]] / [touched[1]] of [field.path_count] entries, identical first-hit atlases and renders"
  samples.each_with_index ->(list,i)
    times = list.sort
    late = times.select(->(t) t > ~16.66667).size
    kind = i == 1 ? "projected" : "full"
    << "[label] [kind] [times.size] frames, p50 [times[39]] ms, p95 [times[75]] ms, [late] over 16.67 ms"
    medians = stages[i].map ->(list) (list.sort[9]*1000).round / ~1000.0
    << "[label] [kind] synchronized ms, plan / capture / trace / light [medians]"

-> visibility_cost(tower,tour)
  field = tower.scene.irradiance
  results = [[],[]]
  [0,1,1,0].each ->(k)
    field.cell_visibility = k == 1
    48.times ->(j)
      start = ccall("w_tu_time")
      tour.cue(~11.0+[0,j-8].max / ~30.0)
      ccall("w_tu_begin",0x020912ff)
      tower.draw(tour.time,tour.darkness,true)
      if j == 7
        raise "Capture" if !ccall("w_tu_capture","build/visibility-[k].png")
      ccall("w_tu_end")
      raise "Receiver change invalidated rays" if field.traces > 0
      results[k].push((ccall("w_tu_time")-start)*1000) if j >= 8
  raise "No visible difference" if File.binread("build/visibility-0.png") == File.binread("build/visibility-1.png")
  results.each_with_index ->(list,k)
    times = list.sort
    kind = k == 0 ? "samples" : "cells"
    << "Visibility [kind] [times.size] frames, p50 [times[39]] ms, p95 [times[75]] ms"

raise "Window" if !ccall("w_tu_open","Indirect lighting updates",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/path-"+Random.uuid.to_s,true)
  app.act("map7")
  app.act("edit")
  app.frame()
  app.camera.reset(10,9,~13.8)
  app.camera.tilt(~0.58)
  coast = app.coast
  coast.settle
  grid = app.session.level.grid
  i = grid.index(10,9)
  base = grid.heights[i]
  ["Market","Skylight"].each_with_index ->(label,k)
    if k == 1
      coast.graphics.change(9)
      coast.graphics.change(7)
    app.frame()
    measure(label,coast.scene.irradiance) ->(step)
      grid.heights[i] = base+2*(1-step)
      app.rebuild
      app.scenery.animate(~1.75)
      ccall("w_tu_begin",0x082236ff)
      coast.draw(~1.75)
      raise "Lighting fallback" if coast.film_error != ""
  coast.scene.close
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,false,true,true)
  tour.cue(~11.0)
  tower = Meridian:Orrery.new("assets","demo/shaders",lens)
  tower.film.antialias(false)
  tower.pose(tour.time,tower.pages.capacity)
  ccall("w_tu_begin",0x020912ff)
  tower.draw(tour.time,tour.darkness,true)
  ccall("w_tu_end")
  measure("Shutter",tower.scene.irradiance) ->(step)
    tower.aperture(step == 0)
    ccall("w_tu_begin",0x020912ff)
    tower.draw(tour.time,tour.darkness,true)
  visibility_cost(tower,tour)
  tower.close
ensure
  ccall("w_tu_close")
