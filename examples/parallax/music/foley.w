# Original percussion and sound effects. Every beat spans exactly 20,000 samples.
use ../../../apps/studio/lib/audio
use bubbles
use impacts

-> light_mix(bus, count) (f32[] i64) i64
  channel = 0 ## i64
  while channel < 2
    state = 3123 + channel * 8811 ## i64
    brown = ~0.0 ## f64
    red = ~0.0 ## f64
    prev = ~0.0 ## f64
    i = 0 ## i64
    while i < count
      t = (i ## f64) / ~48000.0 ## f64
      state = (state * 48271) % 2147483647
      v = (state ## f64) / ~1073741824.0 - ~1.0 ## f64
      brown += (v - brown) * ~0.017
      red += (v - red) * ~0.42
      b = i / 20000
      bar = b / 4
      part = bar / 3
      beat = b % 4
      s = ((i % 20000) ## f64) / ~48000.0
      shot = ((i % 240000) ## f64) / ~48000.0
      k = 2*i + channel
      sample = bus[k] ## f64
      a = ~0.0 ## f64
      moving = part == 5 || part == 6 || part == 9 || part == 10 || part == 12 || part == 13 || (part >= 15 && part <= 18)
      if moving
        if beat == 0 || beat == 3 || (beat == 2 && part > 13)
          kick = Math.exp(~-9.8*s)
          a += ~0.32*kick*Math.sin(~295.0*s+~10.0*(~1.0-Math.exp(~-89.0*s)))
          a += ~0.031*v*Math.exp(~-285.0*s)
          sample *= ~1.0-~0.20*kick
        if beat == 2
          a += (~0.135*(red-brown)+~0.045*Math.sin(~1188.0*s))*Math.exp(~-20.0*s)
        hh = ((i % 10000) ## f64) / ~48000.0
        a += ~0.026 * (v-prev) * Math.exp(~-57.0*hh)
      if part == 0 || part == 3 || part == 11 || part == 14
        u = ((i % 48000) ## f64) / ~48000.0
        a += (~0.112 * Math.sin(~8854.0*u)+~0.071*v)*Math.exp(~-120.0*u)
        a += ~0.067*Math.sin(~325.0*u)*Math.exp(~-11.0*u)
      if part == 1 || part == 7 || part == 9 || part == 12 || part == 15 || part == 18 || part == 19
        a += ~0.23*Math.sin(~213.0*shot + ~20.0*(~1.0-Math.exp(~-12.0*shot)))*Math.exp(~-2.2*shot)
        a += ~0.34*brown*Math.exp(~-1.9*shot)
      if part == 0 || part == 4 || part == 6 || part == 8 || part == 11 || part == 14 || part == 17
        d = ~5.0-shot
        a += (brown*~0.6+red*~0.032)*Math.exp(~-3.8*d)
      if part == 7 && shot > ~0.2
        y = shot-~0.2
        a += (~0.068*Math.sin(y*~4212.4)+~0.026*Math.sin(y*~6958.1)+~0.028*Math.sin(y*~11280.1))*Math.exp(~-1.2*y)
      fade = t < ~0.07 ? t / ~0.07 : ~1.0
      fade = (~100.0-t) / ~2.85 if t > ~97.15
      bus[k] = ((sample+a)*fade) ## f32
      prev = v
      i += 1
    channel += 1
  count

-> ring_out(bus, n) (f32[] i64) i64
  i = 0 ## i64
  while i < 38400
    a = ~0.5-~0.5*Math.cos((i ## f64)*~3.14159265/~38400.0)
    j = (n - 1 - i)*2
    bus[j] = ((bus[j] ## f64)*a) ## f32
    bus[j+1] = ((bus[j+1] ## f64)*a) ## f32
    i += 1
  n

-> master(bus, n, target)
  z = f64[1002]
  h = f64[48]
  g = f32[n]
  tp_taps(h)
  top = db_lin(~-2.0)
  2.times ->
    loud = integrated_lufs(z,k_weight_blocks(bus,n,z,4800))
    bus_scale(bus,n*2,db_lin(target - loud))
    tp_gain(bus,n,h,top,g)
    limit_apply(bus,n,g,96,~0.000208312)
  << "Integrated LUFS [integrated_lufs(z,k_weight_blocks(bus,n,z,4800))]"

-> superpose(bus, fx, n, factor) (f32[] f32[] i64 f64) i64
  i = 0 ## i64
  while i < n*2
    k = i + 3360000
    bus[k] = ((bus[k] ## f64) + (fx[i] ## f64)*factor) ## f32
    i += 1
  i

-> bubble_stem(stream, count, speed, origin, n, path)
  bus = f32[n*2]
  heard = sonify(stream,count,bus,n,origin,speed)
  << "[speed]x [heard] complete voices from [count] events"
  raise "incomplete sound coverage" if heard != count || count == 0
  rain_mix(bus,speed,origin,n)
  chamber(bus,n)
  ring_out(bus,n) if speed == 30
  master(bus,n,~-17.0)
  write_wav_s24(path,bus,n,48000)
  bus

path = ".build/lifetimes.bin"
count = File.size(path) / 96
events = File.mmap(path)
stream = events.view_at(0,-32,count*24)
fx = bubble_stem(stream,count,10,6300,720000,"release/Quench-Sound.wav")
bubble_stem(stream,count,30,6960,960000,"release/Boiling-Sound.wav")
bubble_stem(stream,count,1,6300,72000,"release/Real-Time.wav")
events.close
rain = f32[1152000]
rain_mix(rain,60,7830,576000)
chamber(rain,576000)
ring_out(rain,576000)
master(rain,576000,~-17.0)
write_wav_s24("release/Return-Sound.wav",rain,576000,48000)
f = read_wav_f32(ARGV[0])
n = 4800000
raise "short performance" if f[1] < n
bus = f[0]
light_mix(bus, n)
superpose(bus,fx,720000,ARGV[4].to_f)
master(bus,n,~-14.0)
write_wav_s24(ARGV[1],bus,n,48000)
# The W bumper uses bars 22–28 of the same performance.
seal = f32[1120000]
i = 0
while i < 1120000
  seal[i] = bus[3360000+i]
  i += 1
ring_out(seal,560000)
write_wav_s24(ARGV[3],seal,560000,48000)
ring_out(bus,480000)

write_wav_s24(ARGV[2],bus,480000,48000)
