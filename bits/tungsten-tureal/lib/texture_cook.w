use block_encoder
use texture_layout
in Tureal

-> tureal_has_alpha(pixels,n) (u8[] i64) bool
  i = 3
  while i < n
    return true if pixels[i] != 255
    i += 4
  false

-> tureal_srgb(table,sum,weight) (i64[] i64 i64) i64
  return 0 if weight == 0
  v = (sum + weight / 2) / weight
  lo = 0
  hi = 255
  while lo < hi
    mid = (lo+hi) / 2
    if 2*v < table[mid]+table[mid+1]
      hi = mid
    else
      lo = mid+1
  lo

# Filter a full texel footprint, including fractional edges for odd sizes.
# Source x spans [x*dw,(x+1)*dw) and destination u spans [u*w,(u+1)*w).
# Integer weights then sum to w*h in every destination texel.
-> tureal_filter_mip(src,w,h,fmt,ch,table,out) (u8[] i64 i64 i64 i64 i64[] u8[]) i64
  dw = w > 1 ? w / 2 : 1
  dh = h > 1 ? h / 2 : 1
  area = w*h
  v = 0
  while v < dh
    u = 0
    while u < dw
      r = 0 ## i64
      g = 0 ## i64
      b = 0 ## i64
      a = 0 ## i64
      y = v*h / dh
      while y*dh < (v+1)*h
        top = y*dh > v*h ? y*dh : v*h
        bottom = (y+1)*dh < (v+1)*h ? (y+1)*dh : (v+1)*h
        x = u*w / dw
        while x*dw < (u+1)*w
          left = x*dw > u*w ? x*dw : u*w
          right = (x+1)*dw < (u+1)*w ? (x+1)*dw : (u+1)*w
          weight = (right-left)*(bottom-top)
          i = 4*(y*w+x)
          if fmt == 4
            r += src[i+ch]*weight
          elsif fmt == 5
            r += (2*src[i]-255)*weight
            g += (2*src[i+1]-255)*weight
            b += (2*src[i+2]-255)*weight
          else
            weight *= src[i+3]
            a += weight
            r += table[src[i]]*weight
            g += table[src[i+1]]*weight
            b += table[src[i+2]]*weight
          x += 1
        y += 1
      p = 4*(v*dw+u)
      if fmt == 4
        out[p+ch] = (r+area / 2) / area
      elsif fmt == 5
        # Convert to float before squaring large weighted sums.
        fx = r ## f64
        fy = g ## f64
        fz = b ## f64
        length = Math.sqrt(fx*fx+fy*fy+fz*fz)
        if length == 0
          out[p] = 128
          out[p+1] = 128
          out[p+2] = 255
        else
          k = ~127.5 / length
          out[p] = (~128.0+fx*k) ## i64
          out[p+1] = (~128.0+fy*k) ## i64
          out[p+2] = (~128.0+fz*k) ## i64
        out[p+3] = 255
      else
        out[p] = tureal_srgb(table,r,a)
        out[p+1] = tureal_srgb(table,g,a)
        out[p+2] = tureal_srgb(table,b,a)
        out[p+3] = (a+area / 2) / area
      u += 1
    v += 1
  0

+ DdsEncoder
  -> new
    @table = i64[256]
    256.times ->(i)
      v = i / ~255.0
      linear = v <= ~0.04045 ? v / ~12.92 : Math.pow((v+~0.055) / ~1.055,~2.4)
      @table[i] = (linear*65535).round

  -> word(out,p,v)
    4.times ->(i) out[p+i] = (v >> (8*i)) & 255

  -> header(out,w,h,count,fmt)
    codes = [0,0x31545844,0,0x35545844,0x31495441,0x32495441]
    word(out,0,0x20534444)
    word(out,4,124)
    word(out,8,count > 1 ? 0xa1007 : 0x81007)
    word(out,12,h)
    word(out,16,w)
    word(out,20,TextureLayout.size_for(fmt,w,h))
    word(out,28,count)
    word(out,76,32)
    word(out,80,4)
    word(out,84,codes[fmt])
    word(out,108,count > 1 ? 0x401008 : 0x1000)

  -> filter(src,w,h,fmt,ch)
    dst = u8[4*[w / 2,1].max*[h / 2,1].max]
    tureal_filter_mip(src,w,h,fmt,ch,@table,dst)
    dst

  # Formats correspond to BC1, BC3, BC4 and BC5. Color automatically
  # upgrades to BC3 on translucent input. BC4 selects one source plane.
  -> encode(src,w,h,fmt,ch = 0)
    raise "Bad source size" if w <= 0 || h <= 0 || w > 16384 || h > 16384 || w*h > 67108864 || src.size != 4*w*h
    raise "Bad block format" if ![1,3,4,5].include?(fmt) || ch < 0 || ch > 3
    fmt = 3 if fmt == 1 && tureal_has_alpha(src,src.size)
    count = 1
    n = 128+TextureLayout.size_for(fmt,w,h)
    while (w >> count) > 0 || (h >> count) > 0
      n += TextureLayout.size_for(fmt,[w >> count,1].max,[h >> count,1].max)
      count += 1
    out = u8[n]
    header(out,w,h,count,fmt)
    p = 128
    while true
      p = tureal_encode_blocks(src,w,h,fmt,ch,out,p)
      break if w == 1 && h == 1
      src = filter(src,w,h,fmt,ch)
      w = [w / 2,1].max
      h = [h / 2,1].max
    raise "Invalid encoded length" if p != n
    out
