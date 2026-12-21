use ../game/audio_settings

root = File.join(Env.get("TMPDIR") || "/tmp","tidelight-mixer-" + Random.uuid.to_s)
path = root + "/audio.cfg"
begin
  mix = Tidelight:AudioSettings.new(root)
  raise "defaults" if mix.muted || mix.error != "" || mix.levels != [90,82,72,88,70]
  mix.adjust(3,-104)
  mix.adjust(0,99)
  mix.adjust(4,13)
  mix.toggle
  mix.save
  copy = Tidelight:AudioSettings.new(root)
  raise "roundtrip" if !copy.muted || copy.levels != [100,82,72,0,83]
  copy.reset
  raise "reset" if copy.muted || copy.levels != [90,82,72,88,70]
  ["MIX1 1 1 1","MIX1 1 9 4 8 0 101","MIX1 0 4 4 4 1 no","MIX2 1 5 5 5 5 5"].each ->(text)
    File.atomic_write(path,text)
    read = Tidelight:AudioSettings.new(root)
    raise "bad input" if read.muted || read.levels != copy.levels || read.error == ""
  << "PASS channel limits, settings roundtrip and damaged settings recovery"
ensure
  File.delete(path) if File.file?(path)
  File.rmdir(root) if File.directory?(root)
