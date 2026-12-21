use ../game/session

-> clear_sound_fixture(path)
  if File.directory?(path)
    File.children(path).each ->(file)
      clear_sound_fixture(File.join(path,file)) if file != "." && file != ".."
    File.rmdir(path)
  elsif File.file?(path)
    File.delete(path)

root = File.join(Env.get("TMPDIR") || "/tmp","tidelight-audio-" + Random.uuid.to_s)
assets = File.join(__DIR__,"../assets")
fixture = File.join(__DIR__,"../../../spec/fixtures/codec/tone.wav")
begin
  chart = Tidelight:Island.load_text("TIDELIGHT 1 4\nHggB\ngggg\n0000\n0000\n")
  e = Tidelight:Editor.new(chart)
  e.choose("mill")
  e.target(1)
  before = chart.encode
  e.choose_sound("chimes")
  e.target(1)
  e.tune(15,3,2)
  raise "layer" if e.level.sounds[1].encode != "chimes 55 11 night" || e.level.props[1].key != "mill"
  layer = chart.encode
  raise "version" if !layer.starts_with?("TIDELIGHT 6 4 2") || chart.encode(true,false) != before
  raise "identity" if Tidelight:Island.load_text(layer).encode != layer
  e.use_tool("sound_select")
  e.target(1)
  e.use_tool("sound_move")
  e.target(6)
  raise "move" if e.level.sounds[1] != nil || e.level.sounds[6].volume != 55 || e.level.props[1] == nil
  e.undo
  e.redo
  e.undo
  raise "history" if e.level.encode != layer || e.selected != -1
  e.copy_rect(0,1)
  e.rotate_stamp
  e.paste(2)
  raise "stamp" if e.level.sounds[6].radius != 11 || e.level.props[6].turn != 6
  e.resize(1)
  raise "resize" if e.level.sounds[15].key != "chimes" || e.level.sounds[8].volume != 55
  e.undo
  e.use_tool("sound_erase")
  e.target(6)
  e.target(1)
  raise "erase" if e.level.props.size != 2 || e.level.sounds.size > 0 || !e.level.encode.starts_with?("TIDELIGHT 2")
  << "PASS sound and prop layers, version identity, move, edit, undo, redo, stamp and resize"
  ["S 8 bell 1 1 day","S 0 lost 1 2 day","S 0 wind 200 2 day","S 0 wind 0 0 day","S 0 bell 1 1 storm","S 01 bell 1 1 day","S 1 bell 1 1 day"].each ->(row)
    rejected = false
    begin
      Tidelight:Island.load_text(layer + row + "\n")
    rescue error
      rejected = true
    raise "accepted [row]" if !rejected
  point = Tidelight:Emitter.new("wind",20,4,"low")
  raise "condition" if !point.enabled?(false,false) || point.enabled?(false,true) || !point.adjust(0,0,1).enabled?(true,true)
  << "PASS strict sound rows, duplicates, bounds and tide gates"

  s = Tidelight:Session.new(assets,root + "/a")
  s.edit
  s.import_sound(fixture)
  key = s.editor.emitter.key
  raise "WAV index" if !Tureal:Library.wave?(key) || s.library.waves != [key] || s.library.keys.size > 0 || s.library.keys(true).size > 0
  clip = s.library.checked(key).clip
  raise "WAV layout" if clip.channels != 2 || clip.rate != 48000 || clip.frames != 4800
  s.editor.target(10)
  bundle = s.export_chart
  b = Tidelight:Session.new(assets,root + "/b")
  b.play_chart(bundle + "/chart.isle")
  raise "transfer" if !b.custom || b.level.sounds[10].key != key || !b.sounds.include?(key)
  b.store
  b.embark(1)
  b.restore
  raise "restore" if b.level.encode != s.level.encode || b.sound_name(key) != "tone.wav"
  path = bundle + "/library/" + key + "/loop.wav"
  bytes = clip.bytes
  File.open(path,"r+b") ->(f)
    f.seek(100)
    f.write("Z")
  b.embark(0)
  rejected = false
  begin
    b.play_chart(bundle + "/chart.isle")
  rescue error
    rejected = true
  raise "tamper" if !rejected || b.custom
  [0,4,8,16,20,22,24,28,32,34,74].each ->(i)
    bytes[i] = bytes[i] ^ 1
    bad = false
    begin
      Tureal:WaveClip.new(bytes)
    rescue error
      bad = true
    raise "bad WAV at [i]" if !bad
    bytes[i] = bytes[i] ^ 1
  << "PASS RIFF validation, WAV indexing, export, new profile, save, restore and tamper rejection"
  old = b.atlas[6].encode(true,false)
  run = Tidelight:Voyage.new(Tidelight:Island.load_text(old))
  run.command(3557)
  run.save(root + "/b/expedition.sav")
  b.restore
  raise "migration" if b.custom || b.index != 6 || b.voyage.log != [3557] || b.level.sounds.size != 12
  raise "old data changed" if Tidelight:Voyage.load(root + "/b/expedition.sav").chart != old
  File.read(File.join(__DIR__,"../tests/strait.route")).strip.split(" ").each_with_index ->(word,i)
    raise "route" if i != 0 && !run.command(word.to_i)
  run.save(root + "/b/old.sav")
  record = Tidelight:Replay.win(root + "/b/old.sav",b.atlas[6].encode,old)
  raise "lost old record" if record == nil || record.chart != b.atlas[6].encode || record.log != run.log
  << "PASS pre-audio Glass Strait voyage upgrades in memory"
ensure
  clear_sound_fixture(root)
