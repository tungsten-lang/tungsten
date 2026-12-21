use ../game/session
use ../game/soundscape
use ../lib/camera

# Exercise real callbacks without sending anything audible to the speakers.
GC.enable
folder = "build/device-" + Random.uuid.to_s
settings = Tidelight:AudioSettings.new(folder)
settings.toggle
raise "Expected mute" if !settings.muted
session = Tidelight:Session.new("assets",folder)
camera = Tureal:Orbit.new(1280,800)
camera.reset(7,6,12)
game = Tidelight:Soundscape.new(settings)
2.times ->(pass)
  raise "Audio output unavailable" if !Tureal:Audio.connect || !Tureal:Audio.connect
  raise "Stale playback count" if Tureal:Audio.played_frames != 0
  sent = 0
  begin
    if pass == 0
      120.times ->
        frames = Tureal:Audio.needed
        if frames > 0
          Tureal:Audio.push(f64[frames*2])
          sent += frames
        sleep(~0.005)
    else
      180.times ->(i)
        game.click if i%22 == 0
        game.tick(session,camera,~0.0,false)
        raise "Muted master" if game.mix.master != ~0.0
        sleep(~0.016)
      sent = game.mix.clock
      raise "Score transport" if game.score.beat < 8
    raise "Audio stream never drained" if sent < 20000
    consumed = Tureal:Audio.played_frames
    raise "Silent signal meter" if pass == 0 && Tureal:Audio.signal_frames != 0
    raise "Audio callback count" if consumed <= 0 || consumed > sent
    << "PASS [sent] silent frames submitted, [Tureal:Audio.underrun_frames] starved"
  ensure
    Tureal:Audio.close
    Tureal:Audio.close
  raise "Device left open" if Tureal:Audio.needed != 0
