# Samples are interleaved. The source cursor is measured in source frames
# while delays, gates, release times and transport use 48 kHz output frames.
-> tu_clear_audio(out,wet,count) (f64[] f64[] i64) i64
  i = 0 ## i64
  while i < count
    out[i] = ~0.0
    wet[i] = ~0.0
    i += 1
  count

-> tu_sum_voice(src,channels,length,out,wet,start,end_frame,at,step,looping,gains,send,life,release) (f64[] i64 i64 f64[] f64[] i64 i64 f64 f64 bool f64[] f64 i64 i64) f64
  i = start
  left = gains[0]
  right = gains[1]
  ramp = gains[4] ## i64
  while i < end_frame && life != 0
    if at >= length
      if !looping
        break
      at -= (at / (length ## f64)).floor.to_f*(length ## f64)
    base = at ## i64
    fraction = at-(base ## f64)
    j = base*channels
    k = j+channels
    if base+1 == length
      k = looping ? 0 : j
    a = src[j]+fraction*(src[k]-src[j])
    b = a
    if channels == 2
      b = src[j+1]+fraction*(src[k+1]-src[j+1])
    if ramp > 0
      left += (gains[2]-left) / (ramp ## f64)
      right += (gains[3]-right) / (ramp ## f64)
      ramp -= 1
    env = ~1.0
    if life > 0
      if life < release
        env = (life ## f64) / (release ## f64)
      life -= 1
    a *= left*env
    b *= right*env
    out[i*2] += a
    out[i*2+1] += b
    wet[i*2] += a*send
    wet[i*2+1] += b*send
    at += step
    i += 1
  gains[0] = left
  gains[1] = right
  gains[4] = (ramp ## f64)
  at

# Four delay lines, an orthogonal feedback matrix and damped reflections.
# A different projection feeds each ear. The output stage preserves quiet
# samples exactly and rounds loud peaks into the range [-1,1].
-> tu_ceiling(x) (f64) f64
  if x > ~0.72
    return ~1.0-~0.0784 / (x-~0.44)
  if x < -~0.72
    return -~1.0+~0.0784 / (-x-~0.44)
  x

-> tu_master(out,wet,room,state,n,clock,gain) (f64[] f64[] f64[] f64[] i64 i64 f64) i64
  a = state[0]
  b = state[1]
  c = state[2]
  d = state[3]
  volume = state[4]
  ramp = state[5] ## i64
  i = 0 ## i64
  while i < n
    j = (clock+i)%1493
    k = (clock+i)%2111+1493
    l = (clock+i)%2683+3604
    m = (clock+i)%3251+6287
    a += ~0.41*(room[j]-a)
    b += ~0.38*(room[k]-b)
    c += ~0.43*(room[l]-c)
    d += ~0.34*(room[m]-d)
    left = wet[2*i]
    right = wet[2*i+1]
    room[j] = left + ~0.39*(a+b+c+d)
    room[k] = right + ~0.39*(a-b+c-d)
    room[l] = -right + ~0.39*(a+b-c-d)
    room[m] = left + ~0.39*(a-b-c+d)
    if ramp > 0
      volume += (gain-volume) / (ramp ## f64)
      ramp -= 1
    out[2*i] = tu_ceiling(volume*(out[2*i]+~0.36*(a+c-d)))
    out[2*i+1] = tu_ceiling(volume*(out[2*i+1]+~0.36*(b+d-a)))
    i += 1
  state[0] = a
  state[1] = b
  state[2] = c
  state[3] = d
  state[4] = volume
  state[5] = (ramp ## f64)
  n
