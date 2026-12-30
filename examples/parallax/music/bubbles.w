# Per-pocket sound radiation. Input is the ordered 24-float BubbleEvent
# stream from scene/heat.metal. All start times use the solver clock.
-> event_sample(tick, origin, slow) (i64 i64 i64) i64
  ((tick-origin)*80*slow + 1) / 3

# Small-amplitude radial resonance, including immersion head and the
# Laplace correction. Effective gas exponent 1.30. SI units throughout.
-> bubble_hz(r, y) (f64 f64) f64
  depth = y < ~0.0 ? ~-0.060*y : ~0.0
  pressure = ~101325.0 + ~10398.6*depth
  Math.sqrt((~3.9*pressure + ~0.324162 / r) / ~1060.0) / (~6.283185307*r)

# Each radiating impulse has its own oscillator and band-limited turbulence.
# Filter frequencies increase with a shrinking radius. An opening cap sweeps
# its Helmholtz mode according to the increasing radius of its aperture.
-> radiate(out, frames, onset, pan, seed, gain, freq, bend, decay, air, cutoff, aperture) (f32[] i64 i64 f64 i64 f64 f64 f64 f64 f64 f64 f64) f64
  x = pan ## f64
  x = ~0.96 if x > ~0.96
  x = ~-0.96 if x < ~-0.96
  left = Math.sqrt(~0.5-~0.50*x)
  right = Math.sqrt(~0.5+~0.50*x)
  delay = (x*~19.0) ## i64
  l = onset + (delay > 0 ? delay : 0)
  r = onset + (delay < 0 ? -delay : 0)
  n = (decay*~264000.0) ## i64
  state = seed ## i64
  # A diffuse field has no common phase across sites. Coherent oscillators
  # would falsely make the entire pool ring at the numerical step rate.
  phase = (((seed*69621) % 2147483647) ## f64)*~0.00000000292583616
  fast = ~0.0 ## f64
  slow = ~0.0 ## f64
  unit = ~1.0 / (~48000.0*decay)
  damp = Math.exp(~0.0-unit)
  bright = ~1.0-Math.exp(~-0.0001309*cutoff)
  dark = ~1.0-Math.exp(~-0.0000218*cutoff)
  attack = ~1.0 - Math.exp(~-14.0*unit)
  edge = ~0.0 ## f64
  level = ~1.0 ## f64
  energy = ~0.0 ## f64
  j = 0 ## i64
  while j < n && l < frames && r < frames
    state = (state*48271) % 2147483647
    white = (state ## f64) / ~1073741824.0-~1.0
    fast += bright*(white-fast)
    slow += dark*(fast-slow)
    hz = freq*(~1.0+bend*(~1.0-level))
    if aperture > ~0.0
      a = (j ## f64) / aperture
      a = ~1.0 if a > ~1.0
      hz *= Math.sqrt(a)
    hz = ~17200.0 if hz > ~17200.0
    phase += hz*~0.000130899694
    edge += attack*(~1.0-edge)
    signal = gain*edge*level*(Math.sin(phase) + air*(fast-slow))
    if l >= 0 && r >= 0
      out[2*l] = ((out[2*l] ## f64)+left*signal) ## f32
      out[2*r+1] = ((out[2*r+1] ## f64)+right*signal) ## f32
      energy += signal*signal
    level *= damp
    l += 1
    r += 1
    j += 1
  energy

-> sonify(events, count, out, frames, origin, speed) (f32[] i64 f32[] i64 i64 i64) i64
  heard = 0 ## i64
  i = 0 ## i64
  stretch = speed ## f64
  # Editorial pitch compression keeps sub-mm bubbles in the audible range.
  pitch = ~0.15
  pitch = ~0.093 if speed == 30
  pitch = ~1.0 if speed == 1
  while i < count
    k = i*24
    born = events[k] ## i64
    freed = events[k+1] ## i64
    end_tick = events[k+3] ## i64
    x0 = events[k+4] ## f64
    y0 = events[k+5] ## f64
    site = events[k+6] ## i64
    slip = events[k+7] ## f64
    x = events[k+8] ## f64
    y = events[k+9] ## f64
    r = events[k+11] ## f64
    peak = events[k+15] ## f64
    mass = events[k+16] ## f64
    gas = events[k+18] ## f64
    opening = events[k+19] ## f64
    jet = events[k+23] ## f64
    seed = 1 + ((site+1)*91815541 + born*2654435761) % 2147483000
    # Distribute unresolved inception and pinch-off inside their integration
    # intervals. Keep rupture on the exact step when the cap fails.
    sub = ((seed*48271) % 2147483647) * 80 * speed / 6442450941
    birth = event_sample(born,origin,speed) - sub
    leave = event_sample(freed,origin,speed) - sub
    finish = event_sample(end_tick,origin,speed)
    mm = peak*~1000.0
    f0 = bubble_hz(peak,y0)*pitch
    # Damping from viscous and radiation losses plus a thermal loss term.
    omega = f0*~6.283185307 / pitch
    loss = ~0.0069 / (~1060.0*peak*peak) + omega*omega*peak / ~3000.0 + ~0.039*omega
    decay = ~1.0 / (loss*pitch)
    growth = mm / Math.sqrt(~1.0+((freed-born) ## f64))
    power = mm*mm
    strength = power*(~0.17+slip) / (~1.0+slip)
    a = radiate(out,frames,birth,x0,seed,~0.16*growth,f0*~1.8,~-0.43,decay*~0.39,~4.30,~8700.0,~0.0)
    b = radiate(out,frames,leave,x0,seed+7,~0.56*strength,f0,~0.08,decay,~0.91,~3800.0,~0.0)
    end_energy = ~0.0 ## f64
    if mass > ~0.0
      # Air escaping through an opening with end correction 1.7 a.
      # The radiating aperture grows at the measured cap retraction speed.
      film = events[k+17] ## f64
      aperture = ~0.63*r
      hz = ~54.59*Math.sqrt(~0.75*aperture*aperture / (r*r*r*(film+~1.7*aperture)))
      vent = (~1.333333*r / gas)*Math.sqrt(stretch)
      pop = mass*gas*~0.044
      color = ~2800.0 + ~1.54*gas / r
      # Duration follows gas residence time. The per-vent noise sums to hiss.
      end_energy = radiate(out,frames,finish,x,seed+17,pop,hz*pitch,~0.12,vent+~0.00052,~3.6,color,opening*stretch*~48000.0)
      if jet > ~0.0
        # A lower, delayed pulse as the capillary wave converges at the axis.
        tau = Math.sqrt(~1060.0*r*r*r / ~0.05589)
        impact = finish + (((opening+~1.45*tau)*stretch*~48000.0) ## i64)
        thump = ~0.0007 + ~5.4*r
        end_energy += radiate(out,frames,impact,x,seed+29,mass*jet*~0.29,bubble_hz(r,y)*pitch*~0.67,~0.91,thump*~1.65,~0.41,~1370.0,~0.0)
    else
      # Subcooled collapse. A small residual cavity produces a sharp upward
      # sweep, attenuated in proportion to the immersed path to the surface.
      depth = y < ~0.0 ? ~-0.06*y : ~0.0
      remain = r / peak
      rush = ~1.0 / Math.sqrt(~1.0+((end_tick-freed) ## f64))
      amp = power*rush*~0.91*Math.exp(~-17.0*depth)
      end_energy = radiate(out,frames,finish,x,seed+43,amp,f0*~1.15,~2.3*(~1.0-remain),decay*~0.5,~1.28,~5400.0,~0.0)
    heard += 1 if a > ~0.0 && b > ~0.0 && end_energy > ~0.0
    i += 1
  heard

# Short cross-fed reflections. Every echo comes from the dry event field.
-> chamber(bus, frames) (f32[] i64) i64
  l = ~0.0 ## f64
  r = ~0.0 ## f64
  i = 1385 ## i64
  while i < frames
    k = 2*i
    l += ~0.36*((bus[k-922+1] ## f64)*~0.21+(bus[k-2766] ## f64)*~0.17-l)
    r += ~0.36*((bus[k-1226] ## f64)*~0.21+(bus[k-2138+1] ## f64)*~0.17-r)
    bus[k] = ((bus[k] ## f64)+l) ## f32
    bus[k+1] = ((bus[k+1] ## f64)+r) ## f32
    i += 1
  frames
