use game/tour
use game/helm_flight

-> play(app,assets,storage)
  app.run ->(settings)
    Tidelight:CoastalTour.new(assets,storage,false,settings).play

# Transient frame and audio data must be reclaimed over a long session.
GC.enable
args = argv()
exit(0) if Tureal:ReductionJob.worker(args)
if args.size > 0 && args[0] == "--reduce-model"
  raise "Use --reduce-model SOURCE PERCENT OUTPUT_DIRECTORY" if args.size != 4 || args[2].to_i.to_s != args[2]
  Tureal:ReducedModel.cook(args[1],args[2].to_i,args[3])
  exit(0)
# Parse unsigned seconds before creating a graphics context. Keep this
# numeric CLI independent of the full Regex runtime in the Linux player.
-> bake_seconds(text)
  raise "Expected seconds from 0 to 86400" if text.empty? || text.size > 32
  point = false
  text.size.times ->(i)
    b = text.byte_at(i)
    if b == 46 && !point && i > 0 && i+1 < text.size
      point = true
    elsif b < 48 || b > 57
      raise "Invalid seconds"
  time = text.to_f
  raise "Time exceeds one day" if time > 86400
  time

bake = args.size > 0 && args[0] == "--bake-shader"
if bake
  raise "Use --bake-shader SOURCE SIZE SECONDS OUTPUT.png" if args.size != 5 || args[2].to_i.to_s != args[2]
  seconds = bake_seconds(args[3])
inspect = (args.size == 2 || args.size == 4) && args[0] == "--inspect"
play_chart = (args.size == 2 || args.size == 4) && args[0] == "--play"
entry = (args.size == 1 || (args.size == 3 && args[1] == "--capture")) ? args[0] : ""
shortcut = ["--loom-editor","--skylark-editor","--crown-inlet","--shipwright-editor","--flotilla-editor","--regatta-editor","--lagoon","--water-editor","--high-pass","--sky-editor","--outer-reef","--breakers-editor","--saltglass","--garden","--optics-editor","--tides-editor"].include?(entry)
snapshot = ((inspect || play_chart) && args.size == 4 && args[2] == "--capture") || (shortcut && args.size == 3)
capture = args.size == 2 && args[0] == "--capture"
studies = {"--loom": "loom","--skylark": "skylark","--shipwright": "shipwright","--flotilla": "flotilla","--regatta": "regatta","--stillwater": "stillwater","--pulse": "pulse","--sunbreak": "sunbreak","--breakers": "breakers","--tides": "tides","--focus": "focus","--optics": "optics","--lanterns": "lanterns","--breeze": "breeze","--windward": "windward","--passage": "passage","--chartwork": "chartwork","--sunlight": "sunlight","--headlands": "headlands","--wayfinder": "wayfinder","--strata": "strata","--edits": "edits","--crossing": "crossing","--landfall": "landfall"}
recordings = {"--record-loom": "loom","--record-skylark": "skylark","--record-shipwright": "shipwright","--record-flotilla": "flotilla","--record-regatta": "regatta","--record-stillwater": "stillwater","--record-pulse": "pulse","--record-sunbreak": "sunbreak","--record-breakers": "breakers","--record-tides": "tides","--record-focus": "focus","--record-optics": "optics","--record-lanterns": "lanterns","--record-breeze": "breeze","--record-windward": "windward","--record-passage": "passage","--record-chartwork": "chartwork","--record-sunlight": "sunlight","--record-headlands": "headlands","--record-wayfinder": "wayfinder","--record-strata": "strata","--record": "","--record-edits": "edits","--record-crossing": "crossing","--record-landfall": "landfall"}
record = args.size == 3 && recordings.has_key?(args[0])
helm_record = args.size == 3 && args[0] == "--record-helm"
helm = helm_record || entry == "--helm"
study = args.size == 1 ? studies[args[0]] : nil
dir = ccall("w_tu_dir")
assets = Env.get("TUREAL_ASSETS") || dir + "../Resources/assets"
assets = dir + "assets" if !File.directory?(assets)
assets = dir + "../assets" if !File.directory?(assets)
assets = "assets" if !File.directory?(assets)
storage = Env.get("TIDELIGHT_HOME") || (Env.get("HOME") || ".") + "/.tidelight"
raise "Missing assets directory" if !File.directory?(assets)
raise "Could not open a 3D window" if !ccall("w_tu_open","Tidelight",helm ? 1280 : 1440,helm ? 800 : 900,capture || snapshot || record || helm_record || bake)
begin
  if helm
    flight = Tidelight:HelmFlight.new(assets,storage)
    if helm_record
      flight.record(args[1],args[2])
    else
      flight.play
  elsif record
    mode = recordings[args[0]]
    Tidelight:CoastalTour.new(assets,storage,true,nil,mode).record(args[1],args[2])
  elsif study != nil
    Tidelight:CoastalTour.new(assets,storage,false,nil,study).play
  elsif bake
    scene = Tureal:Scene.new(1440,900,assets+"/shaders")
    pattern = scene.pattern(args[1],args[2].to_i)
    pattern.render(seconds,~1.0 / 60,(seconds*60).round)
    pattern.bake(args[4])
    scene.close
  elsif inspect
    inspector = Tureal:Inspector.new(Tureal:Hud.new,assets,args[1],false,"terrain",storage+"/cooked/")
    if snapshot
      inspector.frame(args[3])
    else
      inspector.run
    inspector.close
  elsif play_chart || shortcut
    app = Tidelight:App.new(assets,storage,snapshot)
    if entry == "--crown-inlet"
      app.act("map13")
    elsif entry == "--loom-editor"
      Tidelight:Loom.editor(app,assets)
    elsif entry == "--skylark-editor"
      Tidelight:Skylark.editor(app)
    elsif entry == "--flotilla-editor" || entry == "--shipwright-editor"
      Tidelight:Flotilla.editor(app,assets,entry == "--shipwright-editor")
    elsif entry == "--regatta-editor"
      Tidelight:Regatta.editor(app,assets)
    elsif entry == "--water-editor"
      Tidelight:Stillwater.editor(app)
    elsif entry == "--lagoon"
      app.act("map12")
    elsif entry == "--sky-editor"
      Tidelight:Sunbreak.editor(app)
    elsif entry == "--high-pass"
      app.act("map11")
    elsif entry == "--breakers-editor"
      Tidelight:Breakers.editor(app)
    elsif entry == "--outer-reef"
      app.act("map10")
    elsif entry == "--tides-editor"
      Tidelight:Tides.editor(app)
    elsif entry == "--saltglass"
      app.act("map9")
    elsif entry == "--optics-editor"
      Tidelight:Optics.editor(app,assets)
    elsif entry == "--garden"
      app.play_chart(assets+"/levels/windward.isle")
      app.act("edit")
      app.act("foliage")
      app.camera.reset(10,8,~11.0)
    else
      app.play_chart(args[1])
    if snapshot
      app.frame(args[play_chart ? 3 : 2])
    else
      play(app,assets,storage)
  elsif capture
    app = Tidelight:App.new(assets,storage,true)
    out = args[1]
    File.mkdir_p(out)
    app.record_audio(out + "/mix.wav")
    app.frame(out + "/voyage.png")
    app.act("edit")
    app.frame(out + "/editor.png")
    app.act("lighting")
    app.frame(out + "/dusk.png")
    app.act("lighting")
    app.frame(out + "/night.png")
    app.act("lighting")
    app.act("objects")
    app.frame(out + "/objects.png")
    app.act("terrain")
    app.act("inspect")
    app.frame(out + "/material.png")
    app.inspection("close")
    app.act("surface")
    app.frame(out + "/surface.png")
    app.act("check")
    app.frame(out + "/report.png")
    app.act("test")
    app.frame(out + "/playtest.png")
    app.act("menu")
    app.frame(out + "/guide.png")
    app.act("audio")
    app.frame(out + "/audio.png")
    app.act("back")
    app.act("menu")
    app.act("edit")
    app.act("leave")
    app.act("map3")
    app.act("atlas")
    app.frame(out + "/atlas.png")
    app.act("atlas")
    app.act("survey")
    app.frame(out + "/rescue.png")
    app.act("rest")
    app.frame(out + "/tide.png")
    app.finish_audio
    app.act("map6")
    app.frame(out + "/strait.png")
    app.act("atlas")
    app.frame(out + "/long-voyage.png")
    app.act("atlas")
    app.act("edit")
    app.act("copy")
    app.camera.reset(~39.0,~44.0,~12.0)
    app.frame(out + "/strait-editor.png")
    app.record_audio(out + "/sound-layer.wav")
    app.act("sounds")
    app.act("sound_select")
    app.place(3720)
    app.act("audition")
    app.frame(out + "/sound-layer.png")
    119.times -> app.frame()
    app.finish_audio
    app.act("leave")
    app.act("map7")
    app.camera.reset(10,10,~6.4)
    app.frame(out + "/market.png")
    app.order(221)
    raise "Trade failed" if app.session.voyage.prisms != 2
    app.frame(out + "/trade.png")
    app.act("edit")
    app.act("copy")
    app.act("lamps")
    app.act("lamp_select")
    app.session.editor.target(221)
    app.camera.reset(10,10,~7.2)
    app.frame(out + "/lights.png")
    raise "Missing market lights" if app.coast.scene.light_grid.count < 30
    app.act("menu")
    app.act("graphics")
    app.act("defaults")
    app.act("up")
    raise "Missing reflection scale" if app.graphics_panel.row != 13
    app.act("lower")
    app.frame(out + "/mirror-quarter.png")
    raise "Quarter mirror" if app.coast.film.mirror_width != 360 || app.coast.film.raster_width != 1440
    app.act("lower")
    app.frame(out + "/mirror-full.png")
    raise "Full mirror" if app.coast.film.mirror_width != 1440 || app.coast.film.raster_width != 1440
    app.act("defaults")
    app.act("up")
    raise "Missing lamp filter" if app.graphics_panel.row != 12
    app.act("higher")
    app.frame(out + "/soft-lamps.png")
    raise "Soft lamps inactive" if app.coast.scene.local_shadows.soft_radius <= 0
    app.act("lower")
    app.act("up")
    raise "Missing sun filter" if app.graphics_panel.row != 11
    app.act("higher")
    app.frame(out + "/soft-sun.png")
    raise "Soft sunlight inactive" if app.coast.scene.sun_radius <= 0
    app.act("lower")
    app.act("up")
    raise "Missing render scale" if app.graphics_panel.row != 10
    app.act("up")
    app.act("higher")
    app.frame(out + "/skylight.png")
    raise "Missing skylight" if !app.coast.scene.irradiance.extended
    app.act("up")
    app.act("higher")
    app.act("up")
    app.act("lower")
    9.times ->(i) app.frame()
    app.frame(out + "/temporal.png")
    raise "Missing temporal AA" if app.coast.film.samples < 8
    raise "Missing light bounces" if app.coast.scene.irradiance.passes != 4
    3.times -> app.act("down")
    3.times -> app.act("lower")
    9.times -> app.frame()
    app.frame(out + "/upscaled.png")
    film = app.coast.film
    raise "Missing temporal upscaling" if film.samples < 8 || film.raster_width != 965 || film.raster_height != 603
    app.act("defaults")
    4.times -> app.act("up")
    app.frame(out + "/indirect-on.png")
    raise "Incorrect native raster" if film.raster_width != 1440 || film.raster_height != 900
    raise "Missing indirect setting" if app.graphics_panel.row != 6
    app.act("higher")
    app.frame(out + "/indirect-off.png")
    raise "Indirect bypass" if app.coast.scene.irradiance.strength != 0
    app.act("higher")
    app.act("up")
    app.frame(out + "/lamp-settings.png")
    raise "Missing lamp setting" if app.graphics_panel.row != 5
    app.act("higher")
    app.act("higher")
    app.frame(out + "/lamp-off.png")
    raise "Lamp bypass" if app.coast.scene.local_shadows.pixels != 0
    app.act("defaults")
    app.frame(out + "/lamp-on.png")
    raise "Lamp restore" if app.coast.scene.local_shadows.pixels != 128
    app.act("back")
    app.act("menu")
    app.frame("",out + "/postcard.png")
    raise "Missing integrated exposure" if app.coast.film.grid != 5
    app.frame()
    raise "Photo mode still active" if app.coast.film.grid != 1
    app.act("map8")
    app.act("atlas")
    app.frame(out + "/bell-atlas.png")
    app.act("atlas")
    app.act("plan")
    app.select_cell(171)
    app.frame(out + "/bell.png")
    [195,172,171].each ->(order)
      raise "Unexpected west leg" if app.hud.planner.next_order != order
      app.act("advance_course")
      app.animate(~2.0)
    app.act("port_pin")
    app.act("advance_course")
    raise "Expected high tide" if !app.session.voyage.high? || app.hud.planner.next_order != 194
    app.frame(out + "/course.png")
    << "Rendered Tidelight to [out]"
  else
    app = Tidelight:App.new(assets,storage,false)
    app.act("edit") if args.size > 0 && args[0] == "--editor"
    app.act("map8") if args.size == 1 && args[0] == "--bell"
    app.act("tour") if args.size == 1 && args[0] == "--tour"
    play(app,assets,storage)
ensure
  ccall("w_tu_close")
