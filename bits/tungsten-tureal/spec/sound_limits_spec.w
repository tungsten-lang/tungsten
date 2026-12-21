use ../game/editor

-> reject_sound_placement(e,index)
  before = e.level.encode
  previous = e.past.size
  failed = false
  begin
    e.target(index)
  rescue error
    failed = true
  raise "invalid placement modified chart" if !failed || e.level.encode != before || e.past.size != previous
  failed = false
  source = before+"S [index] [e.emitter.encode]\n"
  begin
    Tidelight:Island.load_text(source)
  rescue error
    failed = true
  raise "oversize chart accepted" if !failed

level = Tidelight:Island.new(16,9,10)
e = Tidelight:Editor.new(level)
128.times ->(i)
  level.sounds[i] = Tidelight:Emitter.new("bell")
e.choose_sound("wind")
reject_sound_placement(e,128)
e.copy_rect(0,0)
raise "stamp exceeded capacity" if e.paste(128) != false || e.level.sounds.size != 128
e.target(0)
raise "replace at limit" if e.level.sounds[0].key != "wind" || e.level.sounds.size != 128
e.use_tool("sound_move")
e.target(128)
raise "move at limit" if e.level.sounds[0] != nil || e.level.sounds[128].key != "wind"
<< "PASS 128-source limit, rollback, stamp, move and replacement"

chart = Tidelight:Island.new(5,5,10)
e = Tidelight:Editor.new(chart)
8.times ->(i)
  chart.sounds[i] = Tidelight:Emitter.new(("a"*63)+i.to_s+".wav")
e.choose_sound(("b"*64)+".wav")
reject_sound_placement(e,8)
e.target(7)
raise "replacing eighth clip" if chart.waves.size != 8 || chart.waves.last != e.emitter.key
e.target(8)
raise "shared eighth clip" if chart.waves.size != 8 || chart.sounds.size != 9
raise "model library leak" if Tureal:Library.portable?(e.emitter.key) || Tureal:Library.wave?(("a"*64)+".obj")
<< "PASS distinct clip budget, sharing, replacement and separate asset IDs"
