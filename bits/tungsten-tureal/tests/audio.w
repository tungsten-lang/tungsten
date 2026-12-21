use ../lib/output
use ../lib/sound_file

-> energy(samples)
  sum = ~0.0
  samples.each ->(a) sum += a*a
  Math.sqrt(sum / samples.size)

["tone.wav","tone.aiff","tone.flac","tone.mp3","vorbis.ogg","opus.ogg"].each ->(name)
  s = Tureal:SoundFile.read("../../spec/fixtures/codec/" + name)
  raise "format [name]" if s.channels != 2 || s.rate != 48000 || s.frames < 4700
  rms = energy(s.samples)
  raise "silent [name]" if rms < ~0.01 || rms > ~0.4
  << "PASS [name] [s.frames] stereo frames, RMS [rms]"

writer = Tureal:WaveWriter.new("build/pulse.wav")
v = Tureal:Mixer.new
v.play(Tureal:Sound.new(%f64[0.5 -0.25 0.625 0.375],2),"test",1,0,1,true)
[521,307,225].each ->(n) writer.push(v.render(n))
writer.close
pulse = Tureal:SoundFile.read("build/pulse.wav")
raise "size" if pulse.frames != 1053 || File.size("build/pulse.wav") != 44+1053*4
[0,520,768,1024,1052].each ->(i)
  raise "channels" if (pulse.samples[2*i]-~0.5).abs > ~0.00006 || (pulse.samples[2*i+1]+~0.25).abs > ~0.00006
<< "PASS streaming stereo WAV, uneven blocks and signed channels"
