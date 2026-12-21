# Measure full-resolution, display-referred changes before the browser
# scales the captures. Keep unchanged pixels black in the difference view.
use core/codec/media
use core/codec/image/png
use core/raster
GC.enable

-> probe_view(dir,name)
  image = png_decode(File.binread(dir+"/"+name+".png"))
  raise "Expected 1080p [name]" if image.width != 1920 || image.height != 1080
  image.rgba

-> amplify(delta) (i64) i64
  return 255 if delta > 21
  delta*12

args = argv()
a = probe_view(args[0],"orrery")
b = probe_view(args[0],"orrery-sampled")
view = Raster.new(1920,1080,0)
pixels = view.pixels
changed = 0
visible = 0
(1920*1080).times ->(i)
  j = 4*i
  r = (a[j]-b[j]).abs
  g = (a[j+1]-b[j+1]).abs
  blue = (a[j+2]-b[j+2]).abs
  if r+g+blue > 0
    changed += 1
    visible += 1 if r >= 4 || g >= 4 || blue >= 4
    pixels[i] = amplify(r)*65536+amplify(g)*256+amplify(blue)
raise "No lighting change" if visible == 0
raise "Unstable light" if File.binread(args[0]+"/orrery.png") != File.binread(args[0]+"/orrery-restored.png")
view.write_png(args[1])
<< "PASS [changed] changed pixels, [visible] by at least four channel levels, exact restoration"
