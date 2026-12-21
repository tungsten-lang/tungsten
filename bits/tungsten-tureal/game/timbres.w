# Oscillator banks are rendered once. Pitch, placement, release and room
# response belong to the live voice. All times here are measured in seconds.
-> tide_partial(buf,n,hz,amplitude,attack,decay,vibrato,bend) (f64[] i64 f64 f64 f64 f64 f64 f64) i64
  phase = ~0.0
  delta = hz*~0.0001308996938995747
  fall = Math.exp(-decay / ~48000.0)
  attack_step = ~1.0 / (attack*~48000.0)
  ramp = ~0.0
  i = 0 ## i64
  while i < n
    t = (i ## f64) / ~48000.0
    edge = ((n-i) ## f64) / ~3600.0
    edge = ~1.0 if edge > 1
    ramp += attack_step
    ramp = ~1.0 if ramp > 1
    amp = amplitude*edge*ramp*ramp*(~3.0-~2.0*ramp)
    buf[i] += Math.sin(phase)*amp
    mod = ~1.0+bend
    if vibrato != 0
      mod += vibrato*ramp*Math.sin(t*~31.42+~0.23*Math.sin(t*~5.0))
    phase += delta*mod
    amplitude *= fall
    bend *= ~0.99937
    i += 1
  n

-> tide_noise(buf,n,seed,slow,fast,amplitude,decay) (f64[] i64 i64 f64 f64 f64 f64) i64
  a = ~0.0
  b = ~0.0
  fall = Math.exp(-decay / ~48000.0)
  i = 0 ## i64
  while i < n
    seed = (seed*1664525+1013904223) & 4294967295
    white = (seed ## f64)*~4.656612873077393e-10-~1.0
    a += slow*(white-a)
    b += fast*(white-b)
    start = (i ## f64) / ~134.0
    start = ~1.0 if start > 1
    edge = ((n-i) ## f64) / ~1800.0
    edge = ~1.0 if edge > 1
    buf[i] += (b-a)*amplitude*start*edge
    amplitude *= fall
    i += 1
  seed

# Two decorrelated surf beds. A distant breaker grows slowly, the foam
# arrives later and drains faster. Crossfade the last second into the loop.
-> tide_surf(pcm,frames,channel,seed) (f64[] i64 i64 i64) i64
  deep = ~0.0
  wave = ~0.0
  wash = ~0.0
  spray = ~0.0
  last = ~0.0
  i = 0 ## i64
  while i < frames+48000
    seed = (seed*1664525+1013904223) & 4294967295
    white = (seed ## f64)*~4.656612873077393e-10-~1.0
    deep += ~0.006*(white-deep)
    wave += ~0.028*(white-wave)
    wash += ~0.106*(white-wash)
    spray += ~0.36*(white-spray)
    t = (i ## f64) / ~48000.0 + (channel ## f64)*~0.19
    swell = ~0.61+~0.25*Math.sin(~1.54*t+~0.86*Math.sin(t*~0.75))+~0.14*Math.sin(t*~0.72)
    foam = ~0.5+~0.5*Math.sin(~1.54*t-~0.74+~0.86*Math.sin(t*~0.75))
    last = ~0.87*last+~0.13*(spray-wash)
    sample = (wave-deep)*~1.24*swell+(wash-wave)*~0.45*swell+last*~0.65*foam*foam
    if i < frames
      pcm[i*2+channel] = sample
    else
      j = i-frames
      a = (j ## f64)*~0.0000327249234749
      pcm[j*2+channel] = pcm[j*2+channel]*Math.sin(a)+sample*Math.cos(a)
    i += 1
  seed

-> tide_bird(buf,n) (f64[] i64) i64
  i = 0 ## i64
  angle = ~0.0
  while i < n
    t = (i ## f64) / (n ## f64)
    arc = Math.sin(~3.14159265359*t)
    f = ~665.0+~577.0*arc-~277.0*t+~16.0*Math.sin(t*~23.0)
    angle += ~0.0001308996939*f
    amplitude = arc*arc*(~0.74+~0.26*Math.sin(t*~9.0))
    buf[i] += amplitude*(~0.58*Math.sin(angle)+~0.22*Math.sin(angle*~2.0)+~0.08*Math.sin(angle*~3.0))
    i += 1
  n
