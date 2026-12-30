# Temper. 48 kHz stereo mix and true-peak master, adapted from Heat and Studio.
use ../../../apps/studio/lib/audio

# ----------------------------------------------------------------
# PCM WAV (16- or 24-bit, mono or stereo) into an interleaved stereo f32 bus of n frames (zeros past the WAV's end).
-> pcm_bus(u, off, frames, ch, bits, n, bus) (u8[] i64 i64 i64 i64 i64 f32[]) i64
  m = frames
  m = n if m > n
  bps = bits / 8
  i = 0
  while i < m
    c = 0
    while c < 2
      cc = c
      cc = 0 if ch == 1
      p = off + (i * ch + cc) * bps
      v = 0
      s = ~32768.0
      if bps == 2
        v = u[p] + u[p + 1] * 256
        v = v - 65536 if v >= 32768
      else
        v = u[p] + u[p + 1] * 256 + u[p + 2] * 65536
        v = v - 16777216 if v >= 8388608
        s = ~8388608.0
      bus[i * 2 + c] = ((v ## f64) / s) ## f32
      c += 1
    i += 1
  m

-> copy_bus(a, b, n) (f32[] f32[] i64) i64
  i = 0
  while i < n
    b[i] = a[i]
    i += 1
  n

-> lufs_of(bus, n, zs, sub)
  integrated_lufs(zs, k_weight_blocks(bus, n, zs, sub))

-> dbtp(x)
  ~20.0 * Math.log(x) * ~0.4342944819032518

# ---- the leveling, faster (2026-11-13, b67168c1; Erik: "let's go with all of your suggestions") --------------------------------
# Measured on Beethoven's mix (62 min): 115 s, of which 39 s went to the input true peak (only printed; every block oversampled)
# and 57 s to four passes of the limiter's 4x-oversampled peak detection, redone from the source each pass although it is linear
# in the gain. Now:
# - true_peak_x gives true_peak's value but skips the blocks that cannot hold the maximum: same value.
# - tp_env measures the source's oversampled peak per frame once, block by block as the gains need it; tp_gains divides.
# - the gain: plain correction for pass 2, then a secant step (the limiter takes about a quarter of every added dB back, so adding
#   the shortfall took four passes: -0.66, -0.17, -0.045, -0.013 LU).
# The audio differs from the old loop's by the limiter gains' rounding (about -140 dB) and the final gain the passes land on.
# --leveling legacy keeps the old loop byte for byte (level_audio's legacy = 1).

# the largest |sample| of each 256-frame block (both channels) into bm; returns the largest of frames 6 .. n - 7 (the frames
# true_peak counts)
-> tp_blocks(bus, n, bm) (f32[] i64 f64[]) f64
  pk = ~0.0
  i = 0 ## i64
  while i < n
    v = (bus[i * 2] ## f64).abs
    w = (bus[i * 2 + 1] ## f64).abs
    v = w if w > v
    b = i / 256
    bm[b] = v if v > bm[b]
    if i >= 6 && i + 6 < n && v > pk
      pk = v
    i += 1
  pk

# the 4x interpolator's largest gain: the largest sum of |taps| of a phase
-> tp_hsum(h) (f64[]) f64
  best = ~0.0
  p = 0 ## i64
  while p < 4
    s = ~0.0
    k = 0 ## i64
    while k < 12
      s = s + h[p * 12 + k].abs
      k += 1
    best = s if s > best
    p += 1
  best

-> tp_near(bm, nb, b) (f64[] i64 i64) f64
  near = bm[b]
  near = bm[b - 1] if b > 0 && bm[b - 1] > near
  near = bm[b + 1] if b + 1 < nb && bm[b + 1] > near
  near

# true_peak(bus, n, h, floor)'s value. A block whose neighbourhood peak times the interpolator's largest gain stays under the
# sample peak cannot raise the maximum (anything it adds is smaller than a sample already counted), so it is skipped; every
# other block is evaluated as true_peak evaluates it.
-> true_peak_x(bus, n, h, floor) (f32[] i64 f64[] f64) f64
  nb = n / 256 + 1
  bm = f64[nb]
  pk = tp_blocks(bus, n, bm)
  hs = tp_hsum(h) * ~1.000001
  maxtp = pk
  b = 0 ## i64
  while b < nb
    if tp_near(bm, nb, b) * hs > pk
      i = b * 256
      i = 6 if i < 6
      e = b * 256 + 256
      while i < e && i + 6 < n
        c = 0 ## i64
        while c < 2
          x0 = (bus[i * 2 + c] ## f64).abs
          if x0 > floor
            p = 0 ## i64
            while p < 4
              acc = ~0.0
              k = 0 ## i64
              while k < 12
                acc = acc + (bus[(i + k - 5) * 2 + c] ## f64) * h[p * 12 + k]
                k += 1
              acc = acc.abs
              maxtp = acc if acc > maxtp
              p += 1
          c += 1
        i += 1
    b += 1
  maxtp

# the unscaled source's 4x-oversampled peak per frame (both channels; as tp_gain measures it) into env, for the blocks a gain
# g could bring above `safe` (tp_gain's test) that are not done yet. The four phases are summed side by side, each in tp_gain's
# order. Returns the number of blocks measured.
-> tp_env(src, n, h, bm, nb, g, safe, done, env) (f32[] i64 f64[] f64[] i64 f64 f64 i64[] f32[]) i64
  cnt = 0 ## i64
  b = 0 ## i64
  while b < nb
    if done[b] == 0 && tp_near(bm, nb, b) * g > safe
      done[b] = 1
      cnt += 1
      i = b * 256
      hi = i + 256
      hi = n if hi > n
      while i < hi
        e = ~0.0
        c = 0 ## i64
        while c < 2
          tp = (src[i * 2 + c] ## f64).abs
          if i >= 6 && i + 6 < n
            a0 = ~0.0
            a1 = ~0.0
            a2 = ~0.0
            a3 = ~0.0
            k = 0 ## i64
            while k < 12
              x = src[(i + k - 5) * 2 + c] ## f64
              a0 = a0 + x * h[k]
              a1 = a1 + x * h[12 + k]
              a2 = a2 + x * h[24 + k]
              a3 = a3 + x * h[36 + k]
              k += 1
            tp = a0.abs if a0.abs > tp
            tp = a1.abs if a1.abs > tp
            tp = a2.abs if a2.abs > tp
            tp = a3.abs if a3.abs > tp
          e = tp if tp > e
          c += 1
        env[i] = e ## f32
        i += 1
    b += 1
  cnt

# per frame, the gain that keeps gain x env at or under ceil (tp_gain's gains for the bus scaled by `gain`): 1 where it already
# is, and in the blocks under tp_gain's `safe` test
-> tp_gains(env, n, done, bm, nb, gain, safe, ceil, g) (f32[] i64 i64[] f64[] i64 f64 f64 f64 f32[]) i64
  b = 0 ## i64
  while b < nb
    i = b * 256
    hi = i + 256
    hi = n if hi > n
    if done[b] == 1 && tp_near(bm, nb, b) * gain > safe
      while i < hi
        tp = gain * (env[i] ## f64)
        q = ~1.0
        q = ceil / tp if tp > ceil
        g[i] = q ## f32
        i += 1
    else
      while i < hi
        g[i] = ~1.0 ## f32
        i += 1
    b += 1
  0

# The drop, quench and release. A swept sub hit excites three inharmonic
# metal modes. Steam is stereo filtered noise, with short, rising bubble pops.
-> foley(a, n) (f32[] i64) i64
  lane = 0 ## i64
  while lane < 2
    seed = 7471 + lane * 4567 ## i64
    low = ~0.0 ## f64
    band = ~0.0 ## f64
    prev = ~0.0 ## f64
    dc = ~0.0 ## f64
    i = 0 ## i64
    while i < n
      t = (i ## f64) / ~48000.0 ## f64
      z = ~0.0 ## f64
      if t >= ~28.0 && t < ~34.0
        seed = (seed * 1664525 + 1013904223) & 4294967295
        noise = (seed ## f64) / ~2147483648.0 - ~1.0 ## f64
        low += ~0.033 * (noise - low)
        band += ~0.59 * (noise - band)
        d = t - ~29.68 ## f64
        if d < ~0.0
          z = low * ~0.45 * Math.exp(d * ~3.7)
        else
          hiss = (~1.0 - Math.exp(~-34.0*d)) * Math.exp(~-0.83*d) ## f64
          z = (~0.16 * (band - low) + ~0.38 * low) * hiss
          z += ~0.26 * Math.sin(~6.2831853 * (~46.0*d + ~3.7*(~1.0-Math.exp(~-32.0*d)))) * Math.exp(~-5.0*d)
          f = d * ~27.0 + (lane ## f64) * ~0.43 ## f64
          x = f - ((f ## i64) ## f64) ## f64
          z += ~0.085 * Math.sin(x * (~35.0+~61.0*x)) * Math.exp(~-6.0*x) * hiss
      if t >= ~4.0 && t < ~6.0 || t >= ~30.0 && t < ~32.0 || t >= ~112.0 && t < ~114.0
        b = t - (t < ~6.0 ? ~4.0 : (t < ~32.0 ? ~30.0 : ~112.0)) ## f64
        z += (~0.075*Math.sin(~3564.0*b)+~0.041*Math.sin(~8271.0*b)+~0.022*Math.sin(~14389.0*b))*Math.exp(~-5.5*b)
      idx = 2 * i + lane
      raw = (a[idx] ## f64) + z ## f64
      dc = raw - prev + ~0.9974 * dc
      prev = raw
      fade = t > ~118.0 ? (~120.0-t)*~0.5 : ~1.0 ## f64
      a[idx] = (dc * fade) ## f32
      i += 1
    lane += 1
  n

# The mix leveled as the studio engine levels a cut, written to wav: {lufs_in:, tp_in:, gain_db:, lufs:, tp:, passes:}.
# legacy = 1: the loop before 2026-11-13 (tp_gain on every pass, the shortfall added), byte for byte.
-> level_audio(src_wav, wav, n, target, tp_db, margin, legacy)
  info = wav_info(src_wav)
  die("mix.wav: " + info[3].to_s + " Hz; the BS.1770 filters here are for 48 kHz") if info[3] != 48000
  die("mix.wav: " + info[4].to_s + "-bit; expected 16- or 24-bit PCM") if info[5] || (info[4] != 16 && info[4] != 24)
  ch = info[2]
  die("mix.wav: " + ch.to_s + " channels") if ch < 1 || ch > 2
  frames = info[1] / (ch * info[4] / 8)
  src = f32[n * 2]
  mm = File.mmap(src_wav)
  pcm_bus(mm.as_u8, info[0], frames, ch, info[4], n, src)
  mm.close
  foley(src, n)
  sub = 4800
  zs = f64[n / sub + 1]
  h = f64[48]
  tp_taps(h)
  lufs_in = lufs_of(src, n, zs, sub)
  tp_in = true_peak_x(src, n, h, ~0.0)
  ceil = db_lin(tp_db - margin)
  bus = f32[n * 2]
  g = f32[n]
  gain_db = target - lufs_in
  after = lufs_in
  passes = 0
  rel = ~1.0 - Math.exp((~0.0 - ~1.0) / (~0.1 * ~48000.0))
  if legacy == 1
    # The limiter takes a little loudness off the peaks: re-gain the source by what it took and limit again.
    while passes < 4
      copy_bus(src, bus, n * 2)
      bus_scale(bus, n * 2, db_lin(gain_db))
      tp_gain(bus, n, h, ceil, g)
      limit_apply(bus, n, g, 96, rel)
      after = lufs_of(bus, n, zs, sub)
      passes += 1
      break if (after - target).abs <= ~0.02
      gain_db = gain_db + (target - after)
  else
    nb = n / 256 + 1
    bm = f64[nb]
    tp_blocks(src, n, bm)
    done = i64[nb]
    env = f32[n]
    safe = ceil / ~1.7
    ga = ~0.0
    la = ~0.0
    while passes < 4
      lin = db_lin(gain_db)
      tp_env(src, n, h, bm, nb, lin, safe, done, env)
      copy_bus(src, bus, n * 2)
      bus_scale(bus, n * 2, lin)
      tp_gains(env, n, done, bm, nb, lin, safe, ceil, g)
      limit_apply(bus, n, g, 96, rel)
      after = lufs_of(bus, n, zs, sub)
      passes += 1
      break if (after - target).abs <= ~0.02
      nxt = gain_db + (target - after)
      # from the third pass: the secant through the last two passes (kept to plausible slopes; else the plain correction)
      if passes >= 2 && gain_db != ga
        slope = (after - la) / (gain_db - ga)
        nxt = gain_db + (target - after) / slope if slope > ~0.2 && slope < ~1.2
      ga = gain_db
      la = after
      gain_db = nxt
  tp = true_peak_x(bus, n, h, ceil * ~0.5)
  write_wav_s24(wav, bus, n, 48000)
  {lufs_in: lufs_in, tp_in: dbtp(tp_in), gain_db: gain_db, lufs: after, tp: dbtp(tp), passes: passes, source_frames: frames}

# ----------------------------------------------------------------
a = argv()
r = level_audio(a[0], a[1], (a[2].to_f * ~48000.0).round.to_i, a.size > 3 ? a[3].to_f : ~-14.0, a.size > 4 ? a[4].to_f : ~-1.5, a.size > 5 ? a[5].to_f : ~0.3, 0)
<< "in [r[:lufs_in].round(2)] LUFS, [r[:tp_in].round(2)] dBTP; gain [r[:gain_db].round(2)] dB; out [r[:lufs].round(2)] LUFS, [r[:tp].round(2)] dBTP after [r[:passes]] passes"
