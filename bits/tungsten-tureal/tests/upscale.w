# Matched spatial and temporal resolves of the same moving scene.
# Measure in output RGB against a full-resolution 25-sample reference.
use ../game/app
use ../demo/orrery
use ../demo/tour
use quality
GC.enable

-> compare_scale(film,name,w,h,capture,&)
  reduced = argv().include?("--half") ? 50 : 67
  name += "-half" if reduced == 50
  labels = ["reference","native","spatial","temporal"]
  errors = [0,0,0,0]
  changes = [0,0,0,0]
  n = w*h*4
  2.times ->(k)
    ideal = []
    labels.each_with_index ->(label,index)
      percent = index < 2 ? 100 : reduced
      enabled = index == 1 || index == 3
      film.render_scale(percent)
      film.antialias(enabled)
      film.supersample(index == 0 ? 5 : 1)
      film.reset_history
      last = nil
      20.times ->(i)
        j = i-12
        # A reference needs no history but does need identical residency.
        next if index == 0 && j < 0
        yield k,j,percent,enabled
        raise "Incorrect output" if film.width != w || film.height != h
        raise "Incorrect raster" if film.raster_width != (w*percent+50) / 100 || film.raster_height != (h*percent+50) / 100
        if j >= 0
          pixels = u8[n]
          raise "Readback" if !ccall("w_tu_read_rgba",pixels)
          if index == 0
            ideal.push(pixels)
          else
            errors[index] += residual(pixels,ideal[j],pixels,ideal[j],n,0)
            changes[index] += residual(pixels,ideal[j],last,ideal[j-1],n,1) if j > 0
          last = pixels
          if capture && (j == 0 || j == 7)
            raise "Capture" if !ccall("w_tu_capture","build/[name]-[k]-[j]-[label].png")
        ccall("w_tu_end")
  labels.each_with_index ->(label,i)
    if i > 0
      rgb = Math.sqrt(errors[i] / (16*w*h*3).to_f)
      delta = Math.sqrt(changes[i] / (14*w*h*3).to_f)
      << "[name] [label] [w]x[h] 16 frames RGB RMSE [rgb], change RMSE [delta]"

  raise "Temporal scaling error" if errors[3] >= errors[2] || changes[3] >= changes[2]
  << "PASS [name] matching raster sizes and lower color and change error than spatial scaling"

market = argv().include?("--market")
quick = argv().include?("--quick")
w = market ? 1440 : 1920
h = market ? 900 : 1080
w = w / 2+1 if quick
h = h / 2+1 if quick
raise "Window" if !ccall("w_tu_open","Temporal scaling",w,h,true)
begin
  if market
    app = Tidelight:App.new("assets","build/scale-"+Random.uuid.to_s,true)
    app.act("map7")
    app.act("edit")
    app.frame()
    lens = app.camera
    coast = app.coast
    compare_scale(coast.film,"market-scale",w,h,!quick) ->(k,j,pct,aa)
      if j == -12 || j == 0
        lens.reset(10,9,k == 0 ? ~13.8 : ~6.0)
        lens.tilt(~0.58)
        coast.graphics.change(8) if coast.graphics.temporal != aa
        while coast.graphics.percent != pct
          coast.graphics.change(10,-1)
        coast.settle
      lens.turn(~0.72+j*(k == 0 ? ~0.004 : ~0.009)-lens.yaw)
      t = (k == 0 ? ~1.0 : ~7.5)+j / ~30.0
      app.scenery.animate(t)
      ccall("w_tu_begin",0x082236ff)
      coast.draw(t,coast.film.grid)
      raise "Graphics fallback" if coast.film_error != ""
    coast.scene.close
  else
    lens = Tureal:Lens.new(0,0,1,0,0,0,60)
    tour = Meridian:Tour.new(lens)
    tour.room(false,false,false,true,true)
    tower = Meridian:Orrery.new("assets","demo/shaders",lens)
    compare_scale(tower.film,"eclipse-scale",w,h,!quick) ->(k,j,pct,aa)
      t = (k == 0 ? ~1.0 : ~7.5)+j / ~30.0
      tour.cue(t)
      tower.pose(t,tower.pages.capacity)
      ccall("w_tu_begin",0x020912ff)
      tower.draw(t,tour.darkness,true)
    tower.close
ensure
  ccall("w_tu_close")
