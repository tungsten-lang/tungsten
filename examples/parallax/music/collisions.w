# One air-film transient and one damped surface mode per outgoing body.
# The sound is a sonification. The slow views expand the decay and
# compress pitch independently so even small fragments remain audible.
-> encounter_voice(events, k, rows, out, frames, onset, speed) (f32[] i64 f32[] f32[] i64 i64 i64) f64
  x = events[k+8] ## f64
  u = events[k+11] ## f64
  offset = events[k+15] ## f64
  oh = events[k+17] ## f64
  normal = (events[k+18] ## f64)*(~1.0-offset*offset)
  loss = events[k+19] ## f64
  seed = 1 + (events[k+23] ## i64)*127
  n = events[k+7] ## i64
  diameter = (events[k+20] ## f64)*~2.0
  diameter = (events[k+21] ## f64)*~2.0 if events[k+21] < events[k+20]
  mu = oh*Math.sqrt(~1060.0*~0.05589*diameter)
  stretch = Math.sqrt(speed ## f64)
  gain = ~0.039*Math.sqrt((loss+~0.14*normal)*~1000000000.0)
  cutoff = ~3200.0+~4000.0*u
  noise = ~0.35+offset
  noise += ~1.2 if n == 3
  power = radiate(out,frames,onset,x,seed,gain*~0.52,cutoff / stretch,~0.62,~0.00021*stretch,noise,cutoff,~0.0)
  j = 0 ## i64
  while j < n
    slot = events[k+4+j] ## i64
    base = 40*slot
    r = rows[base+23] ## f64
    share = (rows[base+7] ## f64) / ((events[k+27] ## f64)+(events[k+31] ## f64))
    # Rayleigh-Lamb quadrupole, including viscous decay.
    tau = ~1060.0*r*r / (~5.0*mu)
    omega2 = ~8.0*~0.05589 / (~1060.0*r*r*r)-~1.0 / (tau*tau)
    if omega2 > ~0.0
      freq = Math.sqrt(omega2) / (~6.283185307*(~1.0+~0.19*(stretch-~1.0)))
      tone = freq / Math.sqrt(~1.0+freq*freq / ~225000000.0)
      duration = tau*stretch+~0.00015
      pan = rows[base+4] ## f64
      amplitude = gain*Math.sqrt(share)
      at = onset
      # Ligament retraction staggers the three capillary voices.
      if n == 3
        at += (~48000.0*stretch*Math.sqrt(~1060.0*r*r*r / ~0.05589)) ## i64
      power += radiate(out,frames,at,pan,seed+41+j*37,amplitude,tone,~0.22,duration,~0.13,cutoff,~0.0)
    j += 1
  power

-> midair_mix(events, count, rows, bus, frames, origin, speed, totals) (f32[] i64 f32[] f32[] i64 i64 i64 i64[]) i64
  i = 0 ## i64
  while i < count
    k = 32*i
    stamp = events[k] ## f64
    onset = landing_sample(stamp,origin,speed)
    if onset >= 0 && onset < frames-1
      power = encounter_voice(events,k,rows,bus,frames,onset,speed)
      mode = events[k+1] ## i64
      totals[mode-1] += 1 if power > ~0.0
    i += 1
  i
