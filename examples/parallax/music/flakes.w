# A row is one opening crack, peel, tap on W or crossing of the bath.
# Inputs contain work in nJ, radius in m, mass in µg and speed in m/s.
-> flake_voice(e, k, out, n, origin, speed, totals) (f32[] i64 f32[] i64 f64 i64 i64[]) f64
  at = (((e[k] ## f64)-origin)*(speed ## f64)*~80.0 / ~3.0+~0.5) ## i64
  return ~0.0 if at < 0 || at >= n
  kind = e[k+3] ## i64
  seed = 1+((e[k+1] ## i64)*110351+(e[k] ## i64)*21863+((e[k+2] ## i64)+1000000)*984317+kind*947) % 2147483111
  pan = e[k+4] ## f64
  radius = (e[k+7] ## f64)*~1000000.0
  work = e[k+8] ## f64
  mass = e[k+9] ## f64
  v = e[k+10] ## f64
  hot = (e[k+11] ## f64)-~100.0
  slow = Math.sqrt(speed ## f64)
  # Fracture rows carry edge length, free bodies their equivalent radius.
  # Longer, ragged outlines lower the dominant mode and broaden the peel.
  shape = e[k+12] ## f64
  mode = (~680.0+~164000.0 / (radius+~9.0)) / Math.sqrt(shape)
  if kind == 0
    mode = ~820.0+~109000.0 / (radius+~8.0)
  total = ~0.0 ## f64
  gain = ~0.067*Math.sqrt(work)
  if kind == 0
    # A short, dry crack and the higher mode of the new edge.
    total += radiate(out,n,at,pan,seed,gain,mode,~0.45,~0.00061*slow,~2.6,~12700.0,~0.0)
    total += radiate(out,n,at,pan,seed+21,~0.4*gain,mode*~1.72,~-0.12,~0.00079*slow,~1.2,~9800.0,~0.0)
  elsif kind == 1
    # Peel noise decays into a flutter as the shard spins down.
    total += radiate(out,n,at,pan,seed,gain,mode*~0.68,~-0.44,~0.0017*slow,~3.4*Math.sqrt(shape),~9100.0,~0.0)
  elsif kind == 2
    total += radiate(out,n,at,pan,seed,gain,mode*~1.29,~0.02,~0.0023*slow,~0.54,~11900.0,~0.0)
  else
    # Capillary plip. Only pieces still above boiling can hiss.
    hz = ~390.0+~78000.0 / (radius+~22.0)
    level = ~0.11*Math.sqrt(mass)*(~0.23+v)
    if speed >= 1800
      # Pitch compression for the extreme slow-motion microscope.
      total += radiate(out,n,at,pan,seed,level,hz*~0.39,~0.22,~0.023,~1.28,~3200.0,~0.0)
      total += radiate(out,n,at,pan,seed+12,level*~0.57,hz*~0.21,~-0.17,~0.055,~0.72,~1300.0,~0.0)
    else
      total += radiate(out,n,at,pan,seed,level,hz,~0.62,~0.00184*slow,~0.83,~4200.0,~0.0)
    if hot > ~0.0
      total += radiate(out,n,at,pan,seed+71,~0.0018*Math.sqrt(hot*mass),mode,~-0.39,~0.0028*slow,~5.4,~10600.0,~0.0)
  totals[kind] += 1
  total

-> flake_mix(out,n,origin,speed,focus)
  file = File.mmap(".build/fracture.bin")
  count = File.size(".build/fracture.bin") / 52
  e = file.view_at(0,-32,count*13)
  voices = i64[4]
  j = 0
  while j < count
    if focus < 0 || e[j*13+1].to_i == focus
      flake_voice(e,j*13,out,n,origin+~0.0,speed,voices)
    j += 1
  file.close
  << "flakes [speed] [origin] [n] [focus] [voices[0]] [voices[1]] [voices[2]] [voices[3]]"
