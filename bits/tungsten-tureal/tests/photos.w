# The same command is shared by F10 and the chart editor button.
use ../game/app
GC.enable
raise "Window" if !ccall("w_tu_open","Photos",1440,900,true)
begin
  root = "build/photo-"+Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  app.act("map7")
  app.act("edit")
  app.camera.reset(10,10,~7.2)
  app.coast.graphics.change(8)
  app.frame()
  saved = app.session.editor.level.encode
  picks = []
  5.times ->(row)
    5.times ->(col)
      picks.push(app.pick(600+60*col,330+60*row))
  raise "Empty picking fixture" if picks.select(->(id) id >= 0).size < 12
  app.act("graphics")
  10.times -> app.act("down")
  raise "Render scale missing" if app.graphics_panel.row != 10
  [83,75,67,50,-1,0,100,83,75,67].each ->(pct)
    app.act("lower")
    app.frame()
    f = app.coast.film
    active = pct <= 0 ? 100 : pct
    raise "Incorrect scale [pct]" if f.scale_mode != pct || f.percent != active || f.raster_width != (1440*active+50) / 100 || app.coast.film_error != ""
    raise "Stale resolution" if f.samples != 1 && pct != 100 && pct != 0
    25.times ->(i)
      raise "Selection changed" if app.pick(600+60*(i%5),330+60*(i / 5)) != picks[i]
  app.frame("build/render-scale-panel.png")
  app.act("back")
  raise "Preference lost" if Tidelight:GraphicsSettings.new(root).percent != 67
  << "PASS graphics panel, ten scale selections and 25 fixed editor picks"

  [5,5,1].each_with_index ->(n,i)
    app.act("photo")
    app.frame("build/photo-hud-[i].png")
    raise "Capture changed chart" if saved != app.session.editor.level.encode
    files = File.children(root+"/photos")
    raise "Overwrote photo" if files.size != i+1
    files.each ->(name)
      data = File.binread(root+"/photos/"+name)
      raise "Empty still" if data.size < 50000 || data == File.binread("build/photo-hud-[i].png")
    if n == 5
      raise "No supersampling" if app.coast.film.grid != n || app.coast.film.raster_width != 1440
      app.frame()
      raise "Stale history" if app.coast.film.grid != 1 || app.coast.film.samples != 1 || app.coast.film.raster_width != 965
    app.coast.graphics.change(0) if i == 1
  app.coast.scene.close
  << "PASS three distinct photo files, chart preservation, TAA restart and standard mode"
ensure
  ccall("w_tu_close")
