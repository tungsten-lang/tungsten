use ../lib/tureal
use ../demo/rift
use ../demo/tour
GC.enable

# Run the same sequence with separate and shared submissions. Include partially settled cuts, eviction,
# a forced root, a stationary camera and a return to the initial view.
-> forest_run(combine,terrain)
  lens = Tureal:Lens.new(0,0,1,0,0,0,60)
  tour = Meridian:Tour.new(lens)
  tour.room(false,false,true)
  rift = Meridian:Rift.new("assets","demo/shaders",lens,combine,terrain)
  scene = rift.scene
  film = rift.film
  pages = rift.pages
  frames = []
  calls = 0
  image = u8[960*540*4]
  begin
    64.times ->(i)
      tour.cue(i < 32 ? i / ~2.0 : ~6.0)
      rift.coarse = i == 32
      rift.stream(i == 0 || i == 48 ? 321 : 12)
      film.reset_history if i == 48
      ccall("w_tu_begin",0x020912ff)
      rift.render(tour.time,tour.darkness)
      if i == 63
        raise "Unsettled view" if pages.pending != 0 || pages.uploads != 0
        raise "Readback" if !ccall("w_tu_read_rgba",image)
      ccall("w_tu_end")
      raise "False object motion [i]" if film.moving != 0
      if terrain
        raise "Extra terrain submission" if scene.calls > 5 || scene.shadow_calls > 3 || film.mirror_calls > 4
      frames.push([pages.drawn,pages.uploads,pages.pending,scene.casters,film.reflected,scene.submitted])
      calls += scene.calls+scene.shadow_calls+film.mirror_calls
    raise "Missing page turnover" if pages.evictions == 0 || frames[32][0] != 1 || pages.drawn <= 1
  ensure
    rift.close
  [frames,calls,image]

raise "Window" if !ccall("w_tu_open","Rift batches",960,540,true)
begin
  separate = forest_run(false,false)
  packed = forest_run(true,false)
  shared = forest_run(true,true)
  64.times ->(i)
    raise "Changed forest counts at [i]" if separate[0][i] != packed[0][i]
    raise "Changed terrain counts at [i]" if packed[0][i] != shared[0][i]
  raise "No draw reduction" if packed[1] >= separate[1]
  raise "Terrain submission" if shared[1] >= packed[1]
  squared = 0
  a = separate[2]
  b = packed[2]
  (960*540).times ->(i)
    3.times ->(j)
      raise "Terrain pixel [i] channel [j]" if b[4*i+j] != shared[2][4*i+j]
      delta = a[4*i+j]-b[4*i+j]
      squared += delta*delta
  rms = Math.sqrt(squared / ~1555200.0)
  raise "Changed settled image [rms]" if rms > ~0.5
  << "PASS 64 identical cuts and three-pass triangle counts, [separate[1]] to [packed[1]] to [shared[1]] draws, RGB RMSE [rms], no false velocity"
ensure
  ccall("w_tu_close")
