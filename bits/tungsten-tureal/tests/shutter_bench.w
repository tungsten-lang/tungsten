# The stress test in path_bench changes the roof every frame. Here we
# separate edits by 14 warm frames, with the moving camera, glass and TAA.
use ../lib/tureal
use ../demo/orrery
use ../demo/tour
GC.enable

raise "Window" if !ccall("w_tu_open","Roof changes",1440,900,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,false,true,true)
  tower = Meridian:Orrery.new("assets","demo/shaders",lens)
  field = tower.scene.irradiance
  tour.cue(~7.5)
  tower.pose(tour.time,tower.pages.capacity)
  edits = [[],[]]
  steady = [[],[]]
  [0,1,1,0].each ->(k)
    field.local_updates = k == 1
    tower.film.reset_history
    165.times ->(i)
      start = ccall("w_tu_time")
      tour.cue(~7.5+i / ~30.0)
      tower.aperture(i%30 >= 15)
      ccall("w_tu_begin",0x020912ff)
      tower.draw(tour.time,tour.darkness,true)
      ccall("w_tu_end")
      elapsed = (ccall("w_tu_time")-start)*1000
      if i >= 15
        if i%15 == 0
          raise "Missing trace" if field.updated_paths == 0
          raise "Incorrect policy" if (field.updated_paths < field.path_count) != (k == 1)
          edits[k].push(elapsed)
        else
          raise "Unexpected trace" if field.traces != 0
          steady[k].push(elapsed)
  ["full","projected"].each_with_index ->(mode,k)
    [edits[k],steady[k]].each_with_index ->(values,j)
      list = values.sort
      label = j == 0 ? "edit" : "warm"
      n = list.size
      << "Orbit [mode] [label] [n] frames, p50 [list[n / 2-1]] ms, p95 [list[n*95 / 100-1]] ms"
  tower.close
ensure
  ccall("w_tu_close")
