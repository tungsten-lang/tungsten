use ../lib/sound_field
mix = Tureal:Mixer.new
sound = Tureal:Sound.new(%f64[0.25 -0.12 0.2 -0.24 0.14 -0.1 0.08],1,24000)
field = Tureal:SoundField.new(mix,"sea",2)
points = []
10.times ->(i)
  points.push(Tureal:SoundSource.new(i,sound,i*3,0,0,9,~0.5,~1.5,i))
field.replace(points)
field.update(0,0,0)
raise "budget" if field.active.keys.sort != [0,1]
v = field.active[0]
mix.render(301)
field.update(25,0,0)
raise "pan" if field.active.keys.sort != [8,9]
raise "start offset" if (field.active[8].cursor-points[8].phase(301)).abs > ~0.00001
mix.render(550)
raise "fade" if !v.done || mix.dropped != 0
field.update(80,0,0)
raise "virtual" if field.active.size != 0
mix.render(499)
field.update(0,0,0)
v = field.active[0]
raise "late return" if (v.cursor-points[0].phase(mix.clock)).abs > ~0.00001
field.replace([Tureal:SoundSource.new(0,sound,0,0,0,4,~0.125,~1.5)])
field.update(0,0,0)
raise "lost voice" if v != field.active[0] || v.volume != ~0.125
mix.stop("sea",0)
field.update(0,0,0)
raise "missing replacement" if field.active[0].done || field.active[0] == v
field.clear
raise "clear" if field.sources.size > 0 || field.active.size > 0
<< "PASS virtual sound sources, priority, fading, looping phase, edits and voice replacement"
