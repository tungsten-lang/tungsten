use core/codec/media
use core/codec/image/png
use core/codec/image/jpeg
use core/codec/image/webp
use core/codec/image/gputex
use core/codec/image/bmp
use core/codec/image/tga

# A data map contains numeric samples, even if its encoder attached a
# colour profile. Scope the decoder switch to this synchronous read.
-> tureal_decode_bytes(bytes, color)
  managed = IMG_COLOUR[0]
  begin
    IMG_COLOUR[0] = color
    Image.decode(bytes)
  ensure
    IMG_COLOUR[0] = managed

-> tureal_flip_green(rgba, count) (u8[] i64) i64
  i = 1
  while i < count
    rgba[i] = 255 - rgba[i]
    i += 4
  0

-> tureal_normal_z(rgba, count) (u8[] i64) i64
  i = 0 ## i64
  while i < count
    x = (rgba[i] ## f64) / ~127.5-~1.0
    y = (rgba[i+1] ## f64) / ~127.5-~1.0
    z2 = ~1.0-x*x-y*y
    z = z2 > 0 ? Math.sqrt(z2) : ~0.0
    rgba[i+2] = (z*~127.5+~128.0) ## i64
    i += 4
  0

-> tureal_opaque(rgba, count) (u8[] i64) i64
  i = 3 ## i64
  while i < count
    rgba[i] = 255
    i += 4
  0

-> tureal_extract(rgba, out, count, channel) (u8[] u8[] i64 i64) i64
  i = 0
  while i < count
    out[i] = rgba[i * 4 + channel]
    i += 1
  0

