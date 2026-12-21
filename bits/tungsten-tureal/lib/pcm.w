use mixer

-> tu_encode_s16(pcm,dst,n) (f64[] u8[] i64) i64
  i = 0 ## i64
  while i < n
    sample = pcm[i]
    sample = ~1.0 if sample > 1
    sample = -~1.0 if sample < -1
    value = (sample*~32767.0 + (sample < 0 ? -~0.5 : ~0.5)) ## i64
    dst[2*i] = value & 255
    dst[2*i+1] = (value >> 8) & 255
    i += 1
  n

-> tu_audio_copy(src,dst,offset,n) (f32[] f64[] i64 i64) i64
  i = 0 ## i64
  while i < n
    v = src[i] ## f64
    dst[offset+i] = v >= -8 && v <= 8 ? v : ~0.0
    i += 1
  offset+n
