use core/codec/media
use core/codec/image/png
GC.enable

# Compare independently rendered 1080p views of the same nine samples.
# The center faces the opaque globe, between the two foreground arcs.
-> eclipse_image(dir,stem)
  image = png_decode(File.binread(dir+"/"+stem+".png"))
  raise "Expected 1080p Eclipse" if image.width != 1920 || image.height != 1080
  image.rgba

dir = argv()[0]
lit = eclipse_image(dir,"eclipse")
bare = eclipse_image(dir,"bare")
mask = eclipse_image(dir,"reactive")
ungated = eclipse_image(dir,"unmasked")
gold = 0
center = 0
rings = 0
changed = 0
1080.times ->(y)
  1920.times ->(x)
    p = 4*(y*1920+x)
    if mask[p] > 160 && mask[p] > mask[p+2]+50
      gold += 1
      center += 1 if (x-960).abs < 36 && (y-540).abs < 36
      delta = (lit[p]-bare[p]).abs+(lit[p+1]-bare[p+1]).abs+(lit[p+2]-bare[p+2]).abs
      rings += 1 if delta > 9
      diff = (lit[p]-ungated[p]).abs+(lit[p+1]-ungated[p+1]).abs+(lit[p+2]-ungated[p+2]).abs
      changed += 1 if diff > 3
<< "Eclipse mask [gold], center [center], visible rings [rings], AA changes [changed]"
raise "Missing or overbroad mask" if gold < 10000 || gold > 500000
raise "Occluded arcs in mask" if center > 0
raise "Mask missed the rings" if rings*10 < gold*7
raise "No temporal response" if changed < 2000
<< "PASS ring coverage, opaque occlusion and temporal response"
