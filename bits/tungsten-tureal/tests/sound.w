use ../game/app

# Drive the same pointer hit-testing and capture logic as the live panel.
+ SliderInput < Tureal:Hud
  -> new
    @w = 1280
    @h = 800

  -> point(panel,@mx,@my,@click,@held)
    ccall("w_tu_begin",0x0d3444ff)
    action = panel.command(false)
    ccall("w_tu_end")
    action

GC.enable

raise "window" if !ccall("w_tu_open","Tidelight sound",1280,800,true)
begin
  path = "build/sound-" + Random.uuid.to_s
  app = Tidelight:App.new("assets",path,true)
  pointer = SliderInput.new
  settings = Tidelight:AudioSettings.new(path)
  panel = Tidelight:AudioPanel.new(pointer,settings)
  pointer.point(panel,682,391,true,true)
  raise "drag start [settings.levels]" if panel.row != 2 || settings.levels[2] != 50
  pointer.point(panel,884,492,false,true)
  raise "capture" if settings.levels != [90,82,100,88,70]
  pointer.point(panel,439,340,false,true)
  raise "low limit" if settings.levels[2] != 0
  pointer.point(panel,665,391,false,false)
  pointer.point(panel,800,391,false,true)
  raise "release" if settings.levels[2] != 0
  raise "reset button" if pointer.point(panel,395,628,true,true) != "defaults"
  << "PASS pointer drag, clamping, release outside slider and reset button"
  app.record_audio("build/check-sound.wav")
  audio = app.sound
  app.act("map3")
  app.order(94)
  5.times -> app.frame()
  raise "contact" if audio.steps != 1
  app.act("menu")
  app.act("audio")
  app.act("down")
  app.act("softer")
  app.frame("build/mixer.png")
  raise "music" if app.settings.levels[1] != 77
  app.act("mute")
  app.frame()
  raise "mute" if audio.mix.master != ~0.0
  app.act("back")
  copy = Tidelight:AudioSettings.new(path)
  raise "save" if !copy.muted || copy.levels[1] != 77 || app.audio_panel != nil
  app.act("audio")
  app.act("defaults")
  app.act("back")
  app.frame()
  raise "menu should pause footsteps" if audio.steps != 1 || audio.mix.master != ~0.9
  app.act("menu")
  27.times -> app.frame()
  raise "stride" if audio.steps != 6
  app.order(92)
  18.times -> app.frame()
  raise "pickup before arrival" if audio.arrivals != 0
  4.times -> app.frame()
  raise "pickup" if audio.steps != 10 || audio.arrivals != 1
  [95,-1,99,100,100,-1,102,97].each ->(i)
    app.order(i)
    54.times -> app.frame()
  raise "rescue" if audio.arrivals != 4 || audio.steps != 40 || app.session.voyage.status != "won"
  60.times -> app.frame()
  app.act("watch3")
  40.times -> app.frame()
  app.act("pause")
  contacts = audio.steps
  10.times -> app.frame()
  raise "replay pause" if contacts <= 40 || audio.steps != contacts
  app.act("finish")
  app.frame()
  raise "replay seek" if audio.arrivals != 4 || audio.steps != contacts
  app.act("stop_replay")
  app.act("edit")
  app.frame()
  raise "edit" if audio.score.sailing
  app.act("leave")
  app.frame()
  raise "resume" if !audio.score.sailing
  app.finish_audio
  frames = 5+3+27+22+8*54+60+40+10+3
  raise "sync [audio.mix.clock]" if audio.mix.clock != frames*800 || File.size("build/check-sound.wav") != 44+frames*3200
  raise "voice starvation" if audio.mix.dropped != 0
  << "PASS mixer controls, save, movement, delivery, replay, editor and [frames] video ticks with synchronized audio"
ensure
  ccall("w_tu_close")
