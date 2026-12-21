# Read half floats as signed multiples of 2^-24. Only decode unequal
# components. A driver may contract a multiply-add differently for a
# matrix loaded from a uniform block. Validate coverage separately.
-> velocity_units(bits) (i64) i64
  exponent = (bits / 1024)%32
  mantissa = bits%1024
  if exponent > 0
    mantissa = (1024+mantissa) << (exponent-1)
  bits >= 32768 ? -mantissa : mantissa

# A sample on a depth discontinuity can cross the rasterizer's coverage
# boundary. A new vector may fill an isolated hole only if the old pass
# had all eight neighbors and a neighboring surface supports the new
# vector within one half depth step and 1/8 display pixel on each axis.
-> velocity_gain(a,b,w,h,p) (u8[] u8[] i64 i64 i64) i64
  return 0 if p%w == 0 || p%w == w-1 || p < w || p >= (h-1)*w
  k = p*8
  return 0 if a[k+6]+256*a[k+7] != 0 || b[k+6]+256*b[k+7] != 15360
  x = velocity_units(b[k]+256*b[k+1])
  y = velocity_units(b[k+2]+256*b[k+3])
  z = b[k+4]+256*b[k+5]
  return 0 if z == 0 || z >= 31744
  matches = 0
  j = 0
  while j < 9
    if j != 4
      i = (p+(j / 3-1)*w+j%3-1)*8
      return 0 if a[i+6]+256*a[i+7] != 15360 || b[i+6]+256*b[i+7] != 15360
      dx = (velocity_units(b[i]+256*b[i+1])-x).abs*w
      dy = (velocity_units(b[i+2]+256*b[i+3])-y).abs*h
      if (b[i+4]+256*b[i+5]-z).abs <= 1 && dx <= 2097152 && dy <= 2097152
        matches += 1
    j += 1
  matches

-> velocity_diff(a,b,w,h,peaks) (u8[] u8[] i64 i64 i64[]) i64
  i = 0
  changed = 0
  before = peaks[3]
  while i < w*h*8
    x = a[i]+256*a[i+1]
    y = b[i]+256*b[i+1]
    if x != y
      component = (i / 2)%4
      raise "Nonfinite motion" if (x / 1024)%32 == 31 || (y / 1024)%32 == 31
      pixel = i / 8
      alpha = pixel*8+6
      if a[alpha] != b[alpha] || a[alpha+1] != b[alpha+1]
        if component == 3
          raise "Lost or unsupported vector" if velocity_gain(a,b,w,h,pixel) == 0
          peaks[3] += 1
          raise "Multiple coverage gains in frame" if peaks[3] > before+1
          << "Filled motion hole at [pixel%w], [h-1-pixel / w]"
      elsif component == 2
        # Positive depth. One increment is one representable half step.
        d = (x-y).abs
        peaks[2] = d if d > peaks[2]
      else
        d = (velocity_units(x)-velocity_units(y)).abs*(component == 0 ? w : h)
        peaks[component] = d if d > peaks[component]
      changed += 1
    i += 2
  changed

-> check_velocity(peaks,changed)
  x = peaks[0] / ~16777216.0
  y = peaks[1] / ~16777216.0
  << "Motion [changed] changed components, shared max [x] / [y] px, [peaks[2]] depth steps, [peaks[3]] holes filled"
  raise "Velocity drift" if x > ~0.01 || y > ~0.01 || peaks[2] > 1
  << "PASS shared motion within 0.01 px, one half-float depth step, no coverage lost"
