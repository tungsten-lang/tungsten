use ../lib/mixer

-> near(a,b)
  raise "Expected [b], got [a]" if (a-b).abs > ~0.000001

samples = %f64[0 0.2 0.4 0.6]
mono = Tureal:Sound.new(samples,1,24000)
mix = Tureal:Mixer.new
v = mix.play(mono,"steps",~1.0,-~1.0,~1.0,false,3)
out = mix.render(2)
near(out[0],0)
near(v.cursor,0)
out = mix.render(10)
[0,0,~0.1,~0.2,~0.3,~0.4,~0.5,~0.6,~0.6,0].each_with_index ->(a,i)
  near(out[2*i],a)
  near(out[2*i+1],0)
raise "retired voice" if !v.done || mix.voices.size > 0 || mix.clock != 12
stereo = Tureal:Sound.new(%f64[0.2 -0.5 0.1 -0.2],2)
mix.gain("music",~0.5)
song = mix.play(stereo,"music",~1.0,~0.0,~1.0,true)
out = mix.render(7)
near(out[12],~0.1)
near(out[13],-~0.25)
song.stop(2)
out = mix.render(4)
near(out[0],~0.05)
near(out[2],~0.05)
near(out[4],0)
<< "PASS delayed starts, interpolation, stereo loop, bus gain and release"

space = Tureal:Mixer.new(2)
sound = Tureal:Sound.new(%f64[0.5])
voice = space.play(sound,"world",~1.0,~0.0,~1.0,true,0,4).place(3,0,0,10)
front = space.render(1)
raise "source on right" if front[1] < front[0]*4
space.listen(0,0,0,~3.14159265359)
back = space.render(256)
near(front[1],back[510])
voice.place(0,11,0,10)
far = space.render(257)
near(far[512],0)
old = space.play(sound,"world",~1.0,0,1,true)
space.play(sound,"ui",~1.0,0,1,true,0,2)
low = space.play(sound)
raise "priorities" if !old.done || voice.done || !low.done || space.dropped != 2
space.stop("ui",0)
near(space.render(1)[0],0)
<< "PASS listener rotation, distance, smooth movement, voice limit and priority"

a = Tureal:Mixer.new
b = Tureal:Mixer.new
[a,b].each ->(m)
  m.play(stereo,"music",~3.0,0,~0.73,true,11).gate(1675,101).send = ~0.55
full = a.render(1920)
offset = 0
[7,193,600,1120].each ->(n)
  part = b.render(n)
  (n*2).times ->(i)
    near(part[i],full[offset+i])
    raise "peak" if part[i].abs > 1
  offset += 2*n
raise "no tail" if full[3790].abs < ~0.00001
a.gain("master",0)
silence = a.render(483)
near(silence[962],0)
near(silence[963],0)
<< "PASS reverb tail, block-size independence, peak control and master mute"

c = Tureal:Mixer.new
c.play(mono)
block = c.render(32)
raise "empty sound" if block[6] == 0
kept = c.render(32)
raise "unexpected alias" if block[6] == 0 || kept[6] != 0
reuse = c.render(32,block)
raise "stale sound" if block[6] != 0 || reuse[6] != 0
raise "resizing" if c.render(27,reuse).size != 54
<< "PASS independent renders and reusable streaming buffers"
