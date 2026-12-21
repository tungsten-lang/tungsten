use ../game/tour
GC.enable

-> frozen(tour,label)
  tour.draw(true)
  raise "Capture [label]" if !ccall("w_tu_capture","build/optics-"+label+".png")
  ccall("w_tu_end")
  File.binread("build/optics-"+label+".png")

raise "Window" if !ccall("w_tu_open","Optics",1440,900,true)
begin
  root = "build/optics-"+Random.uuid.to_s
  chart = File.read("assets/levels/causeway.isle")
  tour = Tidelight:CoastalTour.new("assets",root,true,nil,"optics")
  study = tour.study
  game = study.game
  editor = game.session.editor
  atlas = study.atlas
  quick = argv().include?("--quick")
  selected = [21,78,147,180,204,238,276,304,345,374,413,485]
  begin
    Tidelight:Optics.frames.times ->(i)
      tour.step
      tour.step
      next if quick && !selected.include?(i) && i%180 > 9 && i != 239
      tour.draw(false)
      raise "Isolation [i]" if study.isolated != (i >= 180 && i < 360)
      raise "Split [i]" if study.fraction != (study.isolated ? ~0.5 : ~0.0)
      raise "Preset [i]" if study.isolated && study.size != (i-180) / 36
      if selected.include?(i)
        raise "Capture" if !ccall("w_tu_capture","build/optics-[i].png")
        raise "Shadow filter" if atlas.soft_radius <= 0 || atlas.boundary != (1440*study.fraction).round
        << "Frame [i] source size [study.size], [atlas.faces] faces, split [study.fraction]"
      ccall("w_tu_end")
      if i == 238
        tour.toggle(32)
        tour.toggle(72)
        tour.step
        raise "Pause" if tour.tick != 478
        depth = atlas.snapshot
        power = editor.lamp.power
        radius = editor.lamp.radius
        tour.toggle(258)
        images = []
        5.times ->(k)
          tour.toggle(49+k)
          image = frozen(tour,"size-[k]")
          raise "Frozen size [k]" if study.size != k || study.fraction != 0 || !study.isolated
          raise "Changed light" if editor.lamp.radius != radius || editor.lamp.power != power
          raise "Changed shadow map" if depth != atlas.snapshot
          raise "Identical size [k]" if images.include?(image)
          images.push(image)
        tour.toggle(258)
        split = frozen(tour,"split")
        raise "Missing split" if split == images[4] || study.fraction != ~0.5 || depth != atlas.snapshot
        tour.toggle(85)
        frozen(tour,"all")
        raise "Solo" if study.isolated || game.coast.scene.channel_view != 0
        tour.toggle(48)
        frozen(tour,"auto")
        raise "Reset" if !study.isolated || study.size != 1 || study.fraction != ~0.5
        tour.toggle(72)
        tour.toggle(32)
        << "PASS five source sizes, unchanged lamp power, radius and depth, split, solo and reset"
    raise "Planted causeway" if game.scenery.foliage.plants != 1092 || editor.level.encode != chart
    << "PASS tour produces the playable causeway and 1092 plants"
  ensure
    tour.close
  app = Tidelight:App.new("assets",root+"-editor",true)
  begin
    Tidelight:Optics.editor(app,"assets")
    app.frame("build/optics-editor.png")
    raise "Editor preview" if !app.hud.lamp_solo || !app.hud.lamp_split || app.hud.selected_channel < 16
    raise "Editor history" if app.session.editor.past.size != 0 || app.session.editor.level.encode != chart
    app.act("test")
    app.frame()
    raise "Playtest" if app.session.mode != "test" || app.hud.lamp_solo || app.hud.lamp_split
    voyage = app.session.voyage
    File.read("tests/windward.route").strip.split(" ").each_with_index ->(order,i)
      app.order(order.to_i)
      raise "Move [i]" if voyage.log.size != i+1
      app.animate(~2.0)
      app.frame()
    raise "Return" if voyage.log.size != 19 || voyage.day != 6 || voyage.status != "won"
    << "PASS causeway editor and playtest, 19 orders and escort home on day six"
  ensure
    app.coast.scene.close
ensure
  ccall("w_tu_close")
