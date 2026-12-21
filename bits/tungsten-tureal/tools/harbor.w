use ../game/session
use ../game/orchestra
use ../lib/output

# Build an editable, self-contained example using the same commands and
# asset paths as a player's project. A new profile verifies its solution.
GC.enable
dest = argv().first
raise "Supply a new project directory" if dest == nil || File.exist?(dest)
root = "build/harbor-"+Random.uuid.to_s
File.mkdir_p(root)
assets = Env.get("TUREAL_ASSETS") || "assets"

# A four-bar glass buoy call in 6/8. Leave space for the tail to finish
# before the loop wraps. No external recordings are required.
clip = root + "/Harbor call.wav"
writer = Tureal:WaveWriter.new(clip)
bank = Tidelight:Orchestra.new
mix = Tureal:Mixer.new
[[0,7],[1,12],[4,14],[6,7],[9,0],[10,7],[12,12]].each ->(note)
  pitch = Math.pow(~2.0,note[1] / ~12.0)
  mix.play(bank.harp,"call",~0.52,0,pitch,false,note[0]*15000).gate(140000,22000)
  mix.play(bank.bell,"call",~0.18,0,pitch,false,note[0]*15000+40).gate(140000,22000)
15.times -> writer.push(mix.render(24000))
writer.close

s = Tidelight:Session.new(assets,root + "/editor")
s.embark(6)
s.edit
s.import_model(assets + "/models/cutter.obj")
s.editor.target(47*80+39)
s.editor.transform(7,45,0,0,1)
s.import_sound(clip)
s.editor.target(47*80+39)
s.editor.tune(15,3,0)
raise "Invalid example" if !s.test
File.read("tests/strait.route").strip.split(" ").each ->(word)
  raise "Rejected example route" if !s.order(word.to_i)
raise "Unsolved" if s.voyage.status != "won"
s.edit
bundle = s.export_chart
File.write(bundle + "/README.md",File.read("tools/Harbor-Call.md"))
["LICENSE-MIT","LICENSE-APACHE"].each ->(name)
  File.write(bundle + "/" + name,File.read("../../" + name))

copy = Tidelight:Session.new(assets,root + "/player")
copy.edit
copy.import_chart(bundle + "/chart.isle")
raise "Missing assets" if copy.level.imports.size != 1 || copy.level.waves.size != 1
raise "Project mismatch" if copy.level.encode != s.level.encode
copy.watch(-1)
copy.seek(1000)
raise "Missing solution" if copy.voyage.status != "won" || copy.voyage.rescued != 2
File.rename(bundle,dest)
<< "PASS Harbor call, portable cutter and loop, [copy.voyage.log.size] replay orders, day [copy.voyage.day]"
