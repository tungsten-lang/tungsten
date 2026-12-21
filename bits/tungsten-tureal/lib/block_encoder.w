# BC1 color and BC4 scalar blocks. BC3 uses BC4 alpha before BC1 color.
# BC5 uses two independent BC4 blocks. Reuse scratch storage across a mip.
-> tureal_block_rgb(r,g,b) (i64 i64 i64) i64
  r = 0 if r < 0
  g = 0 if g < 0
  b = 0 if b < 0
  r = 255 if r > 255
  g = 255 if g > 255
  b = 255 if b > 255
  (((r*31+127) / 255) << 11) | (((g*63+127) / 255) << 5) | ((b*31+127) / 255)

-> tureal_palette(pal,i,v) (i64[] i64 i64) i64
  r = (v >> 11) & 31
  g = (v >> 5) & 63
  b = v & 31
  pal[i] = (r << 3) | (r >> 2)
  pal[i+1] = (g << 2) | (g >> 4)
  pal[i+2] = (b << 3) | (b >> 2)
  0

-> tureal_color_block(src,out,offset,pal) (u8[] u8[] i64 i64[]) i64
  # Start with the widest pair in the visible texels. Refit both endpoints
  # against their selectors by least squares and keep the best quantized fit.
  a = 0
  b = 0
  farthest = -1
  i = 0
  while i < 64
    if src[i+3] != 0
      j = 0
      while j <= i
        if src[j+3] != 0
          r = src[i]-src[j]
          g = src[i+1]-src[j+1]
          blue = src[i+2]-src[j+2]
          d = r*r+g*g+blue*blue
          if d > farthest
            farthest = d
            a = i
            b = j
        j += 4
    i += 4
  left = tureal_block_rgb(src[a],src[a+1],src[a+2])
  right = tureal_block_rgb(src[b],src[b+1],src[b+2])
  best = 1000000000
  pass = 0
  while pass < 5
    if left < right
      tmp = left
      left = right
      right = tmp
    tureal_palette(pal,0,left)
    tureal_palette(pal,3,right)
    c = 0
    while c < 3
      pal[6+c] = (2*pal[c]+pal[c+3]+1) / 3
      pal[9+c] = (pal[c]+2*pal[c+3]+1) / 3
      c += 1
    aa = 0
    ab = 0
    bb = 0
    ar = 0
    ag = 0
    az = 0
    br = 0
    bg = 0
    bz = 0
    bits = 0 ## i64
    error = 0
    i = 0
    while i < 64
      r = src[i] ## i64
      g = src[i+1] ## i64
      blue = src[i+2] ## i64
      loss = 200000
      index = 0
      j = 0
      while j < 12
        dr = r-pal[j]
        dg = g-pal[j+1]
        db = blue-pal[j+2]
        d = dr*dr+dg*dg+db*db
        if d < loss
          loss = d
          index = j / 3
        j += 3
      bits = bits | (index << (i / 2))
      if src[i+3] != 0
        error += loss
        u = index == 0 ? 3 : (index == 1 ? 0 : 4-index)
        v = 3-u
        aa += u*u
        ab += u*v
        bb += v*v
        ar += u*r
        ag += u*g
        az += u*blue
        br += v*r
        bg += v*g
        bz += v*blue
      i += 4
    break if error >= best
    best = error
    out[offset] = left & 255
    out[offset+1] = left >> 8
    out[offset+2] = right & 255
    out[offset+3] = right >> 8
    i = 0
    while i < 4
      out[offset+4+i] = (bits >> (8*i)) & 255
      i += 1
    det = aa*bb-ab*ab
    break if det == 0 || error == 0
    half = det / 2
    left = tureal_block_rgb((3*(bb*ar-ab*br)+half) / det,(3*(bb*ag-ab*bg)+half) / det,(3*(bb*az-ab*bz)+half) / det)
    right = tureal_block_rgb((3*(aa*br-ab*ar)+half) / det,(3*(aa*bg-ab*ag)+half) / det,(3*(aa*bz-ab*az)+half) / det)
    pass += 1
  0

-> tureal_scalar_block(src,c,out,offset,pal) (u8[] i64 u8[] i64 i64[]) i64
  lo = 255
  hi = 0
  inner_lo = 255
  inner_hi = 0
  i = c
  while i < 64
    t = src[i] ## i64
    lo = t if t < lo
    hi = t if t > hi
    inner_lo = t if t < inner_lo && t > 0
    inner_hi = t if t > inner_hi && t < 255
    i += 4
  # Also try the six-step ramp with exact black and white. This helps
  # masks with isolated extremes and a narrow range of interior values.
  best = 2000000
  mode = 0
  while mode < 2
    steps = mode == 0 ? 7 : 5
    pal[0] = mode == 0 ? hi : inner_lo
    pal[1] = mode == 0 ? lo : inner_hi
    pal[6] = 0
    pal[7] = 255
    k = 1
    while k < steps
      pal[k+1] = ((steps-k)*pal[0]+k*pal[1]+steps / 2) / steps
      k += 1
    bits = 0 ## i64
    error = 0
    i = 0
    while i < 16
      t = src[i*4+c] ## i64
      loss = 65536
      index = 0
      k = 0
      while k < 8
        delta = pal[k]-t
        if delta*delta < loss
          loss = delta*delta
          index = k
        k += 1
      bits = bits | (index << (3*i))
      error += loss
      i += 1
    if error < best
      best = error
      out[offset] = pal[0]
      out[offset+1] = pal[1]
      i = 0
      while i < 6
        out[offset+2+i] = (bits >> (8*i)) & 255
        i += 1
    break if best == 0 || inner_lo > inner_hi
    mode += 1
  0

-> tureal_encode_blocks(src,w,h,format,channel,out,start) (u8[] i64 i64 i64 i64 u8[] i64) i64
  p = start
  block = u8[64]
  pal = i64[12]
  y = 0
  while y < h
    x = 0
    while x < w
      i = 0
      while i < 16
        sx = x+i%4
        sy = y+i / 4
        sx = w-1 if sx >= w
        sy = h-1 if sy >= h
        k = (sy*w+sx)*4
        block[i*4] = src[k]
        block[i*4+1] = src[k+1]
        block[i*4+2] = src[k+2]
        block[i*4+3] = src[k+3]
        i += 1
      if format == 3
        tureal_scalar_block(block,3,out,p,pal)
        p += 8
      if format == 5
        tureal_scalar_block(block,0,out,p,pal)
        p += 8
        tureal_scalar_block(block,1,out,p,pal)
      elsif format == 4
        tureal_scalar_block(block,channel,out,p,pal)
      else
        tureal_color_block(block,out,p,pal)
      p += 8
      x += 4
    y += 4
  p
