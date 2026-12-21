in Tidelight

# Within a unit tile, a nearer occupied column always beats a farther
# one in the same row. When both sides tie, keep both until the shader
# knows the fragment's half of the tile. 0 = center, 4 = open water.
-> shore_row(samples,base,x,width,threshold) (u8[] i64 i64 i64 i64) i64
  if x >= 0 && x < width && samples[base+x] >= threshold
    return 0
  sides = 0
  sides += 1 if x >= 1 && x <= width && samples[base+x-1] >= threshold
  sides += 2 if x >= -1 && x+1 < width && samples[base+x+1] >= threshold
  return sides if sides > 0
  sides = 4
  sides += 1 if x >= 2 && x <= width+1 && samples[base+x-2] >= threshold
  sides += 2 if x >= -2 && x+2 < width && samples[base+x+2] >= threshold
  sides

# Two 3-bit columns per row, five rows per texel. Slide the window
# down the chart. A two-tile apron retains surf beyond the map edge.
-> shore_pack(samples,width,depth,out,left,top,w,h) (u8[] i64 i64 u8[] i64 i64 i64 i64) i64
  x = left-2
  while x < left+w-2
    word = 0x24924924
    # Seed with up to four previous rows even when updating a subregion.
    z = top-4
    z = 0 if z < 0
    while z < top+h
      row = 36
      if z < depth
        dry = shore_row(samples,z*width,x,width,255)
        shelf = shore_row(samples,z*width,x,width,112)
        row = dry | (shelf << 3)
      word = (word >> 6) | (row << 24)
      if z >= top
        at = 4*((z-top)*w+x+2-left)
        out[at] = word & 255
        out[at+1] = (word >> 8) & 255
        out[at+2] = (word >> 16) & 255
        out[at+3] = word >> 24
      z += 1
    x += 1
  0

+ Shore
  -> .pack(samples,width,depth)
    Shore.region(samples,width,depth,0,0,width+4,depth+4)

  -> .region(samples,width,depth,x,z,w,h)
    raise "Invalid shoreline" if width <= 0 || depth <= 0 || samples.size != width*depth
    raise "Outside shoreline" if x < 0 || z < 0 || w <= 0 || h <= 0 || x+w > width+4 || z+h > depth+4
    out = ByteArray.new(4*w*h)
    shore_pack(samples,width,depth,out,x,z,w,h)
    out
