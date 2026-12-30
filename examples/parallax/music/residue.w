use flakes

# At 150x a single physical step spans 4,000 audio frames. Distribute
# each measured release among sub-step jets so it cannot sound the
# solver clock. Preserve its total squared gain as the jet count changes.
-> diffuse_burn(out,frames,start,span,seed,pan,r,dp,dc,speed) (f32[] i64 i64 i64 i64 f64 f64 f64 f64 i64) f64
  state = 1+(seed*32452843) % 2147483629
  state = (state*state) % 2147483629
  grains = 3+speed / 9
  g = 0 ## i64
  power = ~0.0 ## f64
  while g < grains
    state = (state*48271) % 2147483647
    at = start+(g*span + (state % span)) / grains
    state = (state*48271) % 2147483647
    u = (state ## f64) / ~2147483647.0
    state = (state*48271) % 2147483647
    v = (state ## f64) / ~2147483647.0
    loc = ~0.56*pan+~0.5*(v-~0.5)
    width = (~0.0007+u*~0.0016)*Math.sqrt(speed ## f64)
    if dp > ~0.000000001
      freq = (~760.0+~399000.0 / (r+~80.0))*(~0.41+v*v*~1.86)
      gain = ~0.013*Math.sqrt(dp / (grains ## f64))
      power += radiate(out,frames,at,loc,state,gain,freq,~0.41,width,~6.8,~3600.0+~6200.0*u,~0.0)
    if dc > ~0.000000001
      freq = (~320.0+~101000.0 / (r+~13.0))*(~0.61+u*~2.3)
      gain = ~0.021*Math.sqrt(dc / (grains ## f64))
      power += radiate(out,frames,at,loc,state+32,gain,freq,~-0.21,width*~0.75,~5.9,~2900.0+~7100.0*v,~0.0)
    g += 1
  power

# Each Burn describes the step ending at tick e[k]. Time-staggered
# gas escape, carbon oxidation and discrete crust fractures have their
# own spectra. The same source is used in the tank and the isolated film.
-> residue_voice(e, k, out, frames, origin, speed, voices) (f32[] i64 f32[] i64 f64 i64 i64[]) f64
  tick = e[k] ## f64
  start = ((tick-origin-~1.0)*(speed ## f64)*~80.0 / ~3.0+~0.5) ## i64
  stop = ((tick-origin)*(speed ## f64)*~80.0 / ~3.0+~0.5) ## i64
  return ~0.0 if stop <= 0 || start >= frames
  dp = e[k+12] ## f64
  dc = e[k+13] ## f64
  return ~0.0 if dp+dc <= ~0.000000001
  seed = 1+((e[k+27] ## i64)*110351+(e[k] ## i64)*21863) % 2147483111
  span = stop-start
  offset = (seed*773) % span
  first = start+offset
  pan = e[k+4] ## f64
  r = (e[k+7] ## f64)*~1000000.0
  temperature = e[k+2] ## f64
  thickness = (e[k+20] ## f64)*~1000000.0
  slow = Math.sqrt(speed ## f64)
  power = ~0.0 ## f64
  if speed >= 150 || speed == 15
    power += diffuse_burn(out,frames,start,span,seed,pan,r,dp,dc,speed)
    voices[0] += 1 if dp > ~0.000000001
    voices[1] += 1 if dc > ~0.000000001
  elsif dp > ~0.000000001
    # Venting volatiles. The gas flow sets noise amplitude. Smaller
    # deposits move the broad resonance up as the crust burns away.
    gain = ~0.026*Math.sqrt(dp)
    pitch = ~1700.0+~455000.0 / (~50.0+r)
    decay = ~0.00026*slow+~0.00018*(speed ## f64)
    power += radiate(out,frames,first,pan,seed,gain,pitch,~0.3,decay,~5.7,~5400.0+~4.0*temperature,~0.0)
    voices[0] += 1
  if dc > ~0.000000001 && speed < 150 && speed != 15
    # Oxygen starvation is already reflected in the carbon mass lost.
    gain = ~0.022*Math.sqrt(dc)
    pitch = ~610.0+~78000.0 / (~48.0+thickness)
    onset = start+((seed*971) % span)
    power += radiate(out,frames,onset,pan,seed+67,gain,pitch,~-0.16,~0.00057*slow,~4.4,~6400.0,~0.0)
    voices[1] += 1
  power

-> residue_mix(out, n, origin, speed)
  path = ".build/burns.bin"
  count = File.size(path) / 128
  voices = i64[3]
  if count > 0
    file = File.mmap(path)
    e = file.view_at(0,-32,count*32)
    j = 0
    while j < count
      residue_voice(e,j*32,out,n,origin+~0.0,speed,voices)
      j += 1
    file.close
  flake_mix(out,n,origin,speed,-1)
  << "residue [speed] [origin] [n] [voices[0]] [voices[1]] [voices[2]]"
