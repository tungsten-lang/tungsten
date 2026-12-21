use ../game/app
use ../lib/sound_file

GC.enable

-> energy_pair(block)
  a = ~0.0
  b = ~0.0
  i = 0
  while i < block.size
    a += block[i]*block[i]
    b += block[i+1]*block[i+1]
    i += 2
  [a,b]

raise "window" if !ccall("w_tu_open","Sound layer",1280,800,true)
begin
  root = "build/ambience-" + Random.uuid.to_s
  app = Tidelight:App.new("assets",root,true)
  app.record_audio("build/sound-layer.wav")
  a = app.sound.ambience
  field = a.field
  s = app.session
  c = app.camera
  app.act("map6")
  app.frame()
  raise "daytime fog [field.active.keys]" if field.active.keys.sort != [3639,3720]
  app.act("rest")
  app.frame()
  raise "high" if field.active.keys.sort != [3639,3720,3801]
  app.act("edit")
  app.act("sounds")
  app.act("sound_select")
  app.place(3720)
  e = s.editor
  raise "select" if e.emitter.key != "bell" || e.selected != 3720 || s.level.props[3720].key != "buoy"
  c.reset(38,45,14)
  app.act("louder")
  app.act("nearer")
  app.act("condition")
  app.act("audition")
  app.frame("build/sound-tools.png")
  raise "preview" if a.preview == nil || a.preview.done
  raise "edit" if s.level.sounds[3720].encode != "bell 47 8 day" || app.pick(c.project_x(40,46),c.project_y(40,0,46)) != 3720
  app.act("sound_move")
  app.place(3641)
  raise "move" if s.level.sounds[3720] != nil || s.level.sounds[3641].volume != 47
  app.act("undo")
  app.act("lighting")
  app.act("lighting")
  app.frame("build/sound-night.png")
  raise "night" if field.active[3720] != nil || field.active[3639] != nil || field.active[3556] == nil
  app.act("tide")
  app.frame()
  raise "preview tide" if field.active[3801] == nil
  << "PASS sound placement, audition, selection, independent layers, undo, day, night, tide and fog"
  fixture = "../../spec/fixtures/codec/tone.wav"
  app.drop(fixture)
  app.place(3641)
  key = e.emitter.key
  raise "placement" if !Tureal:Library.wave?(key) || s.level.sounds[3641].key != key
  sound = a.sample(s.library,key)
  decoded = Tureal:SoundFile.read(fixture)
  raise "length" if sound.channels != 1 || sound.frames != decoded.frames || sound.rate != decoded.rate
  sound.frames.times ->(i)
    expected = (decoded.samples[i*2]+decoded.samples[i*2+1])*~0.5
    raise "stereo downmix [i]" if (sound.samples[i]-expected).abs > ~0.00002
  app.act("audition")
  app.frame("build/sound-clip.png")
  raise "day-only preview" if field.active[3641] != nil || a.preview.sound != sound
  app.act("lighting")
  app.frame()
  raise "clip" if field.active[3641] == nil
  app.act("save")
  expected = s.level.encode
  app.act("sound_erase")
  app.place(3641)
  app.act("open")
  raise "open" if s.level.encode != expected
  app.act("export")
  path = s.last_export + "/chart.isle"
  app.act("test")
  app.frame()
  raise "test" if s.mode != "test" || field.active[3641] == nil
  app.act("edit")
  app.act("leave")
  app.frame()
  raise "leak" if field.active[3641] != nil || a.preview != nil
  app.finish_audio
  app.coast.scene.close
  app = Tidelight:App.new("assets",root + "/player",true)
  app.record_audio("build/sound-player.wav")
  app.play_chart(path)
  app.frame()
  raise "transfer" if app.sound.ambience.field.active[3641] == nil || app.session.level.encode != expected
  app.camera.focus(70,0,70)
  15.times -> app.frame()
  raise "release" if app.sound.ambience.field.active.size != 0
  app.finish_audio
  app.coast.scene.close
  << "Sound export [path]"
  << "PASS PCM16 against codec, slot, playtest, export to fresh library and release beyond radius"

  # Isolate the loop and verify the actual stereo signal on both sides.
  m = Tureal:Mixer.new
  f = Tureal:SoundField.new(m)
  f.replace([Tureal:SoundSource.new(1,sound,3,0,0,10,~0.4)])
  f.update(0,0,0)
  out = energy_pair(m.render(2400))
  raise "right pan" if out[1] < ~0.001 || out[1] < out[0]*4
  m.listen(0,0,0,~3.14159265)
  m.render(256)
  out = energy_pair(m.render(2400))
  raise "left pan" if out[0] < ~0.001 || out[0] < out[1]*4
  f.update(100,0,0)
  m.render(480)
  raise "retirement" if m.voices.size > 0
  << "PASS rotating listener swaps the dominant stereo channel and departure releases the voice"
ensure
  ccall("w_tu_close")
