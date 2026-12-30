# A strike at compression, filtered jet noise over each evaporation
# interval and the falling pitch of a capillary mode on release. Film
# samples keep fractional clock times even in the microscope edit.
-> film_voice(e, k, bus, frames, origin, speed, totals) (f32[] i64 f32[] i64 f64 i64 i64[]) f64
  scale = (speed ## f64)*(~80.0 / ~3.0)
  onset = (((e[k] ## f64)-origin)*scale+~0.5) ## i64
  stop = (((e[k+1] ## f64)-origin)*scale+~0.5) ## i64
  x = e[k+4] ## f64
  r = e[k+8] ## f64
  gap = e[k+10] ## f64
  u = e[k+12] ## f64
  seed = 1+(((e[k+31] ## i64)*31337)+(e[k] ## i64)*7411) % 2147483000
  slow = Math.sqrt(speed ## f64)
  tau = Math.sqrt(~1060.0*r*r*r / ~0.05589)
  pitch = ~0.45016 / (tau*(~1.0+~0.09*(slow-~1.0)))
  tone = pitch / Math.sqrt(~1.0+pitch*pitch / ~196000000.0)
  weight = Math.sqrt((e[k+18] ## f64)*~0.0001)
  power = ~0.0 ## f64
  if e[k] == e[k+27] && onset >= 0 && onset < frames-1
    strength = ~0.13*u*weight / (~1.0+gap*~50000.0)
    ring = radiate(bus,frames,onset,x,seed,strength,tone,~-0.45,slow*(tau+~0.00016),~0.74,~10900.0,~0.0)
    totals[0] += 1 if ring > ~0.0
    power += ring
  if e[k+16] > 0 && onset < frames && stop > 0
    # Use a separate continuous noise filter for each vapor packet.
    # Its bandwidth follows the escape speed in the annular gap.
    n = stop-onset
    n = 1 if n < 1
    mass = e[k+16] ## f64
    area = ~6.2831853*r*(e[k+9] ## f64)*(gap+~0.000005)
    jet = mass*~0.0000000000001*~48000.0*(speed ## f64) / (~0.598*area*(n ## f64))
    cutoff = ~2700.0+~9500.0*jet / (~8.0+jet)
    gain = ~0.0048*Math.sqrt(mass*~26.67*(speed ## f64) / (n ## f64))
    # Fractional frames share a sample at real time.
    x = ~1.0 if x > ~1.0
    x = ~-1.0 if x < ~-1.0
    left = Math.sqrt(~0.5-~0.46*x)
    right = Math.sqrt(~0.5+~0.46*x)
    seed = 1+(seed*61) % 2147483000
    high = ~1.0-Math.exp(~-0.0001309*cutoff)
    low = ~1.0-Math.exp(~-0.0000327*cutoff)
    a = ~0.0 ## f64
    b = ~0.0 ## f64
    j = 0 ## i64
    while j < n && onset+j < frames
      seed = (seed*48271) % 2147483647
      white = (seed ## f64) / ~1073741824.0-~1.0
      a += high*(white-a)
      b += low*(a-b)
      y = gain*(a-b)
      i = 2*(onset+j)
      if i >= 0
        bus[i] = ((bus[i] ## f64)+left*y) ## f32
        bus[i+1] = ((bus[i+1] ## f64)+right*y) ## f32
        power += y*y
      j += 1
    totals[1] += 1
  if e[k+15] > 0 && stop >= 0 && stop < frames-1
    lift = ~0.096*weight*(e[k+15] ## f64)
    ring = radiate(bus,frames,stop,x,seed+37,lift,tone*~1.15,~-0.23,~2.2*slow*tau,~0.23,~8200.0,~0.0)
    totals[2] += 1 if ring > ~0.0
    power += ring
  power

-> wall_mix(bus, frames, origin, speed)
  path = ".build/films.bin"
  count = File.size(path) / 128
  totals = i64[3]
  if count > 0
    file = File.mmap(path)
    e = file.view_at(0,-32,count*32)
    i = 0
    while i < count
      film_voice(e,32*i,bus,frames,origin+~0.0,speed,totals)
      i += 1
    file.close
  << "wall [speed] [origin] [frames] [totals[0]] [totals[1]] [totals[2]]"
