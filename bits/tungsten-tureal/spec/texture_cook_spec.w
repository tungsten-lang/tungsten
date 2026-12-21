use ../lib/texture_cook

-> cook_pixels(values)
  bytes = u8[values.size]
  values.each_with_index ->(v,i) bytes[i] = v
  bytes

cook = Tureal:DdsEncoder.new
black_white = cook_pixels([0,0,0,255,255,255,255,255])
gray = cook.filter(black_white,2,1,1,0)
raise "gamma" if gray[0] != 188 || gray[1] != 188 || gray[2] != 188 || gray[3] != 255
cutout = cook_pixels([255,0,0,255,0,0,255,0])
edge = cook.filter(cutout,1,2,3,0)
raise "transparent fringe" if edge[0] != 255 || edge[1] != 0 || edge[2] != 0 || edge[3] != 128
ramp = u8[60]
15.times ->(i) ramp[i*4+1] = i%5*50
reduced = cook.filter(ramp,5,3,4,1)
raise "lost odd border" if reduced[1] != 40 || reduced[5] != 160
normals = cook_pixels([255,128,128,255,128,255,128,255])
v = cook.filter(normals,1,2,5,0)
raise "unit normal" if v[0] != 218 || v[1] != 218 || v[2] != 128
<< "PASS linear light, straight alpha edges, odd footprints and renormalized mip normals"

d = cook.encode(black_white,2,1,1)
layout = Tureal:TextureLayout.recognize(d)
raise "BC1" if layout.format != 1 || layout.levels.size != 2 || d.size != 144
raise "black/white endpoints" if d[128] != 255 || d[129] != 255 || d[130] != 0 || d[131] != 0
raise "padded selectors" if d[132] != 1 || d[135] != 1
a = cook.encode(cutout,1,2,1)
raise "BC3" if Tureal:TextureLayout.recognize(a).format != 3 || a[128] != 255 || a[129] != 0 || a[144] != 128
s = cook.encode(ramp,5,3,4,1)
raise "BC4" if Tureal:TextureLayout.recognize(s).levels != [[5,3,128,16,16],[2,1,144,8,8],[1,1,152,8,8]]
raise "scalar filter" if s[152] != 100
n = cook.encode(normals,1,2,5)
raise "BC5" if Tureal:TextureLayout.recognize(n).format != 5 || n[144] != 218 || n[152] != 218
flat = cook.encode(cook_pixels([128,128,255,255]),1,1,5)
raise "single block" if flat.size != 144 || flat[128] != 128 || flat[136] != 128
<< "PASS BC1, automatic BC3, BC4 component, BC5 normal, padding and single-pixel DDS"

# Exactly representable red/blue and alpha ramps in DDS selector order.
# This checks the upper 24 bits of BC3 alpha and all four color choices.
block = u8[64]
16.times ->(i)
  block[i*4] = [255,0,170,85][i%4]
  block[i*4+2] = [0,255,85,170][i%4]
  block[i*4+3] = [255,0,219,182,146,109,73,36][i%8]
encoded = cook.encode(block,4,4,1)
expected = [255,0,136,198,250,136,198,250,0,248,31,0,228,228,228,228]
expected.each_with_index ->(value,i)
  raise "BC3 byte [i] expected [value] got [encoded[128+i]]" if encoded[128+i] != value
<< "PASS exact color and alpha ramps across all 128 block bits"
