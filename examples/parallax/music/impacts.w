# The impact clock retains the contact interpolation within a solver step.
-> landing_sample(tick, origin, speed) (f64 i64 i64) i64
  ((tick-(origin ## f64))*(speed ## f64)*(~80.0 / ~3.0) + ~0.5) ## i64

use collisions
use films
use residue

# One strike per crossing, a separate air oscillation at cavity pinch,
# then a much shorter pulse if that air pocket breaks through the surface.
# Deliberately keep this independent of music or camera cues.
-> returns_audio(records, count, out, frames, origin, speed, hits) (f32[] i64 f32[] i64 i64 i64 i64[]) i64
  slow = speed ## f64
  temporal = Math.sqrt(slow)
  i = 0 ## i64
  while i < count
    k = 40*i
    site = records[k] ## i64
    born = records[k+1] ## i64
    generation = records[k+2] ## i64
    mass = (records[k+7] ## f64)*~0.0001
    x = records[k+12] ## f64
    y = records[k+13] ## f64
    stamp = records[k+15] ## f64
    v = records[k+19] ## f64
    r = records[k+23] ## f64
    air = records[k+24] ## f64
    pinch = records[k+25] ## i64
    oh = records[k+27] ## f64
    exit_tick = records[k+31] ## i64
    branch = records[k+35] ## i64
    seed = 1 + (site*91347489 + born*15485863 + generation*18074933 + branch*31337) % 2147483000
    if stamp > ~0.0
      onset = landing_sample(stamp,origin,speed)
      if onset >= 0 && onset < frames - 1
        tau = Math.sqrt(~1060.0*r*r*r / ~0.05589)
        # The normal impulse and capillary timescale set the weight, pitch
        # and decay. Small grazing returns only make a soft coalescence tick.
        gain = Math.sqrt(mass)*(v+~0.011)*~0.107*Math.exp(~-6.0*oh)
        freq = ~0.54 / (tau*(~1.0+~0.23*temporal))
        duration = ~0.00044+~1.45*tau*temporal
        power = radiate(out,frames,onset,x,seed,gain,freq,~0.42,duration,~1.39,~2400.0+v*~8300.0,~0.0)
        hits[0] += 1 if power > ~0.0
        hits[1] += 1 if generation > 0 && power > ~0.0
      if air > ~0.0
        # Tiny air pockets can resonate above the hearing band. Use a
        # smooth upper limit on top of the slow-motion pitch division.
        base = bubble_hz(air,y) / slow
        tone = base / Math.sqrt(~1.0+(base / ~14500.0)*(base / ~14500.0))
        gain_air = ~0.29*(air*~10000.0)*Math.sqrt(v)
        trapped = event_sample(pinch,origin,speed)
        if trapped >= 0 && trapped < frames - 1
          energy = radiate(out,frames,trapped,x,seed+23,gain_air,tone,~0.11,~4.6 / tone,~0.27,~7700.0,~0.0)
          hits[2] += 1 if energy > ~0.0
        if exit_tick > 0
          pop = event_sample(exit_tick,origin,speed)
          if pop >= 0 && pop < frames - 1
            pan = records[k+28] ## f64
            burst = radiate(out,frames,pop,pan,seed+83,~0.54*gain_air,tone*~0.71,~0.3,~2.8 / tone,~2.08,~12300.0,~9.0)
            hits[3] += 1 if burst > ~0.0
    i += 1
  hits[0]

-> rain_mix(bus, speed, origin, n)
  file = ".build/flights.bin"
  count = File.size(file) / 160
  trace = File.mmap(file)
  rows = trace.view_at(0,-32,count*40)
  totals = i64[4]
  returns_audio(rows,count,bus,n,origin,speed,totals)
  air = ".build/collisions.bin"
  number = File.size(air) / 128
  modes = i64[3]
  if number > 0
    stream = File.mmap(air)
    midair_mix(stream.view_at(0,-32,number*32),number,rows,bus,n,origin,speed,modes)
    stream.close
  << "midair [speed] [origin] [n] [modes[0]] [modes[1]] [modes[2]]"
  wall_mix(bus,n,origin,speed)
  residue_mix(bus,n,origin,speed)
  trace.close
  << "rain [speed] [origin] [n] [totals[0]] [totals[1]] [totals[2]] [totals[3]]"
  raise "missing impact sound" if totals[0] == 0
