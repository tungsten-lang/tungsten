use ../game/shore

# Cover every five-cell row of sea, shallow and dry terrain. Check
# three distinct tile positions and both half tiles against a full scan.
-> check_row(samples,packed,w,h,x,z)
  at = 4*((z+2)*(w+4)+x+2)
  word = packed[at]+256*packed[at+1]+65536*packed[at+2]+16777216*packed[at+3]
  [-1,1].each ->(side)
    offsets = [0,-1,1,side,4,-2,2,side*2]
    rows = word
    5.times ->(r)
      y = z+r-2
      [255,112].each ->(threshold)
        best = 100
        nearest = 4
        5.times ->(j)
          col = x+j-2
          if col >= 0 && col < w && y >= 0 && y < h && samples[y*w+col] >= threshold
            distance = ((col-x)*4-side).abs
            if distance < best
              best = distance
              nearest = col-x
        raise "Shore [x] [z] [side] row [r] at [threshold]" if offsets[rows & 7] != nearest
        rows = rows >> 3
    raise "Unexpected high bits" if rows != 0

samples = ByteArray.new(243*5)
243.times ->(row)
  v = row
  5.times ->(x)
    samples[row*5+x] = [0,112,255][v%3]
    v = v / 3
packed = Tidelight:Shore.pack(samples,5,243)
raise "Lookup size" if packed.size != 4*9*247
243.times ->(z) check_row(samples,packed,5,243,2,z)
9.times ->(i)
  [-2,-1,0,1,241,242,243,244].each ->(z)
    check_row(samples,packed,5,243,i-2,z)
one = ByteArray.new(1)
one[0] = 255
single = Tidelight:Shore.pack(one,1,1)
25.times ->(i) check_row(one,single,1,1,i%5-2,i / 5-2)
<< "PASS all 243 shore rows, both half tiles, single tile and map edges"

# Include every edge of the apron, interior single texels and a tall strip.
[[0,0,5,5],[4,242,5,5],[0,242,3,5],[4,0,5,5],[5,89,1,1],[2,2,1,243],[1,3,7,13]].each ->(r)
  region = Tidelight:Shore.region(samples,5,243,r[0],r[1],r[2],r[3])
  raise "Region size" if region.size != 4*r[2]*r[3]
  region.size.times ->(j)
    at = ((r[1]+j / (4*r[2]))*9+r[0])*4+j%(4*r[2])
    raise "Partial shore" if region[j] != packed[at]
<< "PASS shoreline subregions match the entire packed field"
