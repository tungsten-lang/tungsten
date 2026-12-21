use core/codec/media
use core/codec/image/png
GC.enable

-> rift_image(dir,name)
  image = png_decode(File.binread(dir+"/"+name+".png"))
  raise "Expected 1080p [name]" if image.width != 1920 || image.height != 1080
  image.rgba

# Check the independently rendered images, including the effect of disabling
# one pass with the other still enabled. The top strip is mostly distant sky.
args = argv()
dir = args[0]
mist = rift_image(dir,"alpenglow")
clear = rift_image(dir,"mist-off")
plain = rift_image(dir,"no-contacts")
fog_pixels = 0
contact_pixels = 0
sky = 0
1080.times ->(y)
  1920.times ->(x)
    i = 4*(1920*y+x)
    haze = (mist[i]-clear[i]).abs+(mist[i+1]-clear[i+1]).abs+(mist[i+2]-clear[i+2]).abs
    fog_pixels += 1 if haze > 18
    shade = plain[i]+plain[i+1]+plain[i+2]-mist[i]-mist[i+1]-mist[i+2]
    contact_pixels += 1 if shade > 6
    sky += 1 if y < 80 && x > 1280 && shade.abs > 6
<< "Mist [fog_pixels], contact shade [contact_pixels], changed sky [sky]"
raise "Missing mist" if fog_pixels < 100000
raise "Missing contact shade" if contact_pixels < 5000
raise "Contact response across empty sky" if sky > 100
raise "Unstable Alpenglow" if File.binread(dir+"/alpenglow.png") != File.binread(dir+"/alpenglow-restored.png")
<< "PASS independent mist and contact response, clear sky and exact restoration"

# Optional comparison against a previous build. Matrix multiplication
# for instanced vs single placements may differ at subpixel silhouettes.
if args.size == 2
  ["rift","rift-pages","rift-root","spatial","temporal"].each ->(name)
    a = rift_image(dir,name)
    b = rift_image(args[1],name)
    error = 0
    changed = 0
    (1920*1080).times ->(k)
      i = 4*k
      r = a[i]-b[i]
      g = a[i+1]-b[i+1]
      blue = a[i+2]-b[i+2]
      delta = r*r+g*g+blue*blue
      error += delta
      changed += 1 if delta > 0
    rms = Math.sqrt(error / ~6220800.0)
    << "[name] RGB RMSE [rms] / 255, [changed] changed pixels"
    raise "Unexpected change in [name]" if rms > ~0.5
