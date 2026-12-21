use ../game/tour
GC.enable

raise "Device" if !ccall("w_tu_open","Lanterns",1440,900,true)
begin
  root = "build/lanterns-"+Random.uuid.to_s
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"lanterns")
  quick = argv().include?("--quick")
  study = tour.study
  atlas = study.atlas
  selected = [21,78,100,152,196,247,269,306,344,376,437,497]
  begin
    Tidelight:Lanterns.frames.times ->(i)
      tour.step
      tour.step
      if !quick || selected.include?(i) || selected.include?(i+1) || (i >= 234 && i <= 240)
        tour.draw(false)
        if selected.include?(i)
          raise "Capture" if !ccall("w_tu_capture","build/lanterns-[i].png")
          << "Frame [i] faces [atlas.faces] copies [atlas.copies] draws [atlas.calls] triangles [atlas.triangles] fixed fraction [study.fraction]"
          raise "Mode" if study.cached != (i >= 86) || atlas.soft_radius <= 0 || atlas.masks.size != 22
          raise "Geometry" if study.optimized != (i >= 42) || (i == 78 && atlas.shared_corners == 0)
          raise "Depth" if study.panorama != (i >= 180 && i < 360)
          raise "Copies" if study.cached && !(atlas.copies > 0 && atlas.copies < atlas.faces)
        ccall("w_tu_end")
      if i == 236
        tour.toggle(32)
        tour.toggle(72)
        tour.step
        raise "Pause" if tour.tick != 474
        time = atlas.snapshot
        raise "Solo source" if study.game.coast.scene.channel_view < 16
        tour.toggle(80)
        tour.draw(true)
        ccall("w_tu_end")
        raise "Depth toggle" if study.panorama || atlas.snapshot != time
        tour.toggle(80)
        [~1.0,~0.5,~0.0].each_with_index ->(f,k)
          tour.toggle(86)
          tour.draw(true)
          raise "Frozen filter" if f != study.fraction || atlas.snapshot != time
          raise "Preview" if !ccall("w_tu_capture","build/lanterns-still-[k].png")
          ccall("w_tu_end")
        pixels = u8[1440*900*4]
        raise "Readback" if !ccall("w_tu_read_rgba",pixels)
        tour.toggle(258)
        tour.toggle(71)
        tour.draw(true)
        ccall("w_tu_end")
        hold = u8[1440*900*4]
        raise "Redisplay" if !ccall("w_tu_read_rgba",hold) || hold != pixels
        tour.toggle(85)
        tour.draw(true)
        ccall("w_tu_end")
        raise "Solo toggle" if study.game.coast.scene.channel_view != 0
        tour.toggle(32)
        tour.toggle(72)
      if i == 237
        raise "Tab" if study.cached || atlas.copies != 0 || study.optimized || atlas.indexed_calls != 0
        tour.toggle(48)
      if i == 239
        raise "Reset" if !study.cached || atlas.copies == 0 || !study.optimized
    app = study.game
    raise "Edits" if app.session.editor.past.size != 7 || app.scenery.foliage.plants != 1092
    app.coast.lamp_boundary = 0
    app.camera.reset(~15.13,~9.38,~4.3)
    app.act("profile")
    app.frame()
    app.act("lamp_view")
    app.frame("build/lanterns-editor.png")
    raise "Inspector" if !app.profiler.lamp || app.profiler.lamp_channel < 16 || app.coast.scene.channel_view != 0
    app.act("lamp_view")
    app.frame()
    raise "Lamp stuck" if app.profiler.lamp || app.profiler.lamp_channel != 0
    raise "Storage" if File.directory?(root)
    << "PASS Lanterns, automatic and manual shadow views, redraw, grouped restores, pause, editor and isolated storage"
  ensure
    tour.close
ensure
  ccall("w_tu_close")
