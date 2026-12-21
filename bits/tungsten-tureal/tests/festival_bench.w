# Compare warm animated shadow updates in a fixed editor view.
use ../game/app
use quality
GC.enable
raise "Window" if !ccall("w_tu_open","Festival shadow cache",1440,900,true)
begin
  app = Tidelight:App.new("assets","build/flags-"+Random.uuid.to_s,true)
  app.play_chart("demo/Festival.isle")
  app.act("edit")
  app.act("lighting")
  app.act("lighting")
  app.camera.reset(7,5,~8.0)
  app.frame()
  coast = app.coast
  coast.settle
  atlas = coast.scene.local_shadows
  atlas.auto_layers = false
  reference = []
  cost = [[],[]]
  samples = [[],[]]
  [0,1,1,0].each ->(k)
    atlas.layered = k == 1
    atlas.invalidate
    48.times ->(i)
      t = ~1.0+i / ~30.0
      start = ccall("w_tu_time")
      app.scenery.animate(t)
      ccall("w_tu_begin",0x082236ff)
      coast.draw(t)
      raise "Fallback" if coast.film_error != ""
      if i >= 1 && i < 5
        pixels = u8[1440*900*4]
        raise "No image" if !ccall("w_tu_read_rgba",pixels)
        if reference.size < 4
          reference.push(pixels)
        else
          ref = reference[i-1]
          raise "Cache changed image" if residual(pixels,ref,pixels,ref,1440*900*4,0) != 0
      ccall("w_tu_end")
      if i >= 8
        samples[k].push((ccall("w_tu_time")-start)*1000)
        cost[k].push(atlas.ms)
    raise "No shadow work" if atlas.calls == 0
    << "Layered [atlas.layered], [atlas.faces] faces, [atlas.calls] calls, [atlas.triangles] triangles"
  ["Redraw","Layered"].each_with_index ->(name,k)
    times = samples[k].sort
    << "[name] 80 frames 1440x900, shadow CPU [cost[k].sort[39]] ms, p50 [times[39]] ms, p95 [times[75]] ms"
  << "PASS matching animated local shadows"
  coast.scene.close
ensure
  ccall("w_tu_close")
