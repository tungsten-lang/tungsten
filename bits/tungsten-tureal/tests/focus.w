use ../game/tour
GC.enable

raise "Device" if !ccall("w_tu_open","Focus",1440,900,true)
begin
  root = "build/focus-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"focus")
  quick = argv().include?("--quick")
  study = tour.study
  coast = study.game.coast
  scene = coast.scene
  selected = [24,73,127,161,197,238,276,324,381,422,461,502]
  begin
    Tidelight:Focus.frames.times ->(i)
      tour.step
      tour.step
      next if quick && !selected.include?(i) && i%180 > 9 && (i < 225 || i > 244)
      tour.draw(false)
      film = coast.film
      raise "Cut" if i%180 == 0 && film.samples != 1
      if selected.include?(i)
        raise "Capture" if !ccall("w_tu_capture","build/focus-[i].png")
        << "Frame [i] source [study.sx] [study.sy] samples [film.samples] groups [scene.solid_draws] opaque [scene.solid_triangles] of [scene.submitted] moving [film.moving]"
        raise "Camera path" if scene.solid_triangles <= 0 || scene.solid_triangles > scene.submitted || !film.surface_history || !film.weighted_history
        raise "Split view" if study.inspecting != (i >= 204 && i < 336)
        raise "Motion" if film.moving == 0 || (!quick && film.samples < 8)
      ccall("w_tu_end")
      if i == 238
        tour.toggle(32)
        tour.step
        raise "Pause" if tour.tick != 478
        n = film.samples
        planes = film.view_snapshot
        history = film.history_snapshot
        raise "Missing history" if history == nil
        [true,false,true].each_with_index ->(inspect,j)
          tour.toggle(82) if j > 0
          tour.draw(true)
          raise "Weight view" if study.inspecting != inspect
          raise "Paused buffers" if n != film.samples || planes != film.view_snapshot || history != film.history_snapshot
          ccall("w_tu_end")
        [2,0,4].each ->(zoom)
          tour.toggle(86)
          tour.draw(true)
          raise "Zoom" if study.zoom != zoom
          raise "Frozen history" if n != film.samples || planes != film.view_snapshot
          raise "Preview" if !ccall("w_tu_capture","build/focus-zoom-[zoom].png")
          ccall("w_tu_end")
        tour.toggle(72)
        tour.draw(true)
        still = u8[1440*900*4]
        raise "Readback" if !ccall("w_tu_read_rgba",still)
        ccall("w_tu_end")
        tour.toggle(49)
        tour.toggle(258)
        tour.draw(true)
        hold = u8[1440*900*4]
        raise "Paused change" if !ccall("w_tu_read_rgba",hold) || still != hold || !scene.solid_camera || !film.surface_history
        ccall("w_tu_end")
        tour.toggle(32)
        tour.toggle(72)
      if i == 239
        raise "Cutoff" if film.surface_history || film.samples != 1 || scene.solid_triangles != 0
        tour.toggle(50)
      if i == 240
        raise "Surface" if !film.surface_history || film.weighted_history || film.samples != 1 || scene.solid_camera
        tour.toggle(51)
      if i == 241
        raise "Weighted" if !film.surface_history || !film.weighted_history || film.samples != 1 || scene.solid_camera
        tour.toggle(48)
      raise "Reset" if i == 242 && (!scene.solid_camera || film.samples != 2)
    app = study.game
    app.act("profile")
    app.act("loupe")
    app.frame("build/focus-editor.png")
    raise "Inspector" if !app.profiler.loupe || !app.profiler.magnified
    app.act("flow")
    raise "Flow" if app.profiler.loupe || !app.profiler.flow
    app.act("loupe")
    raise "Sticky flow" if !app.profiler.loupe || app.profiler.flow
    coast.graphics.change(10,-3)
    app.frame()
    raise "Scaled loupe" if !app.profiler.magnified || coast.film.percent != 67
    app.act("history_view")
    app.frame("build/focus-editor-history.png")
    raise "History" if !app.profiler.history || app.profiler.loupe
    app.act("loupe")
    raise "Sticky history" if app.profiler.history || !app.profiler.loupe
    coast.graphics.change(10,3)
    app.frame()
    raise "Native loupe" if !app.profiler.magnified
    app.act("lamp_view")
    raise "Lamp" if app.profiler.loupe || !app.profiler.lamp
    app.act("loupe")
    raise "Sticky lamp" if !app.profiler.loupe || app.profiler.lamp
    app.act("loupe")
    raise "Storage" if app.profiler.loupe || File.directory?(root)
    << "PASS Focus, camera cuts, zoom, pause, history transitions, opaque switch, editor inspector and isolated storage"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
