use ../lib/tureal
use ../demo/rift
use ../demo/tour
GC.enable

# Serialize passes to attribute work. Use --benchmark-rift separately
# for frame times with CPU/GPU overlap, without these extra fences.
raise "Window" if !ccall("w_tu_open","Rift profile",1920,1080,true)
begin
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,true)
  << "Rift median ms, synchronized stages, 180 samples"
  << "variant | stream | sun | mirror | camera | air | temporal | display | sun, mirror, camera triangles | draws"
  ["separate","forest","all","no firs","no terrain","no sky","no water","alpenglow"].each ->(variant)
    rift = Meridian:Rift.new("assets","demo/shaders",lens,variant != "separate",variant != "separate" && variant != "forest")
    scene = rift.scene
    film = rift.film
    rift.alpenglow(variant == "alpenglow")
    tour.cue(~0.0)
    rift.stream(321)
    film.reset_history
    columns = []
    11.times ->(j) columns.push([])
    192.times ->(i)
      tour.cue([0,i-12].max / ~6.0)
      ccall("w_tu_begin",0x020912ff)
      start = ccall("w_tu_fence_time")
      rift.stream(12)
      ready = ccall("w_tu_fence_time")
      scene.nodes.each ->(n)
        n.visible = false if variant == "no firs" && n.group >= 0
        n.visible = false if variant == "no terrain" && n.shader == 6
        n.visible = variant != "no sky" if n.shader == 4
        n.visible = variant != "no water" if n.shader == 5
      ticks = [ccall("w_tu_time")]
      film.timings = ticks
      rift.render(tour.time,tour.darkness)
      ccall("w_tu_end")
      ticks.push(ccall("w_tu_time"))
      raise "Spurious velocity on a replaced page" if film.moving > 0
      if i >= 12
        columns[0].push(ready-start)
        6.times ->(j) columns[j+1].push(ticks[j+1]-ticks[j])
        columns[7].push(scene.casters)
        columns[8].push(film.reflected)
        columns[9].push(scene.submitted)
        columns[10].push(scene.calls+film.mirror_calls+scene.shadow_calls)
    result = variant
    columns.each_with_index ->(column,j)
      value = column.sort[89]
      median = j < 7 ? (value*1000000).round / ~1000.0 : value
      result += " | [median]"
    << result
    rift.close
ensure
  ccall("w_tu_close")
