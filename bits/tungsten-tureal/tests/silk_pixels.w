use core/codec/media
use core/codec/image/png
GC.enable

-> fabric(dir,label)
  photo = png_decode(File.binread(dir+"/silk"+label+".png"))
  raise "Wrong capture dimensions" if photo.width != 1920 || photo.height != 1080
  photo.rgba

# With a locked camera, toggling the wind should change both moving
# silhouettes while the central astrolabe stays fixed.
dir = argv()[0]
vectors = fabric(dir,"-vectors")
still = fabric(dir,"-still")
raised = fabric(dir,"")
calm = fabric(dir,"-calm")
left = 0
right = 0
middle = 0
color = 0
1080.times ->(y)
  1920.times ->(x)
    k = (y*1920+x)*4
    delta = (vectors[k]-still[k]).abs+(vectors[k+1]-still[k+1]).abs+(vectors[k+2]-still[k+2]).abs
    if delta > 140
      left += 1 if x < 600
      right += 1 if x > 1320
      middle += 1 if x >= 600 && x <= 1320
    color += 1 if (raised[k]-calm[k]).abs+(raised[k+1]-calm[k+1]).abs+(raised[k+2]-calm[k+2]).abs > 30
<< "Silk changed [color] color pixels. Vector response left [left], right [right], center [middle]"
raise "Missing cloth" if left < 50000 || right < 50000 || color < 100000
raise "False motion" if middle > 100
raise "Wind restore" if File.binread(dir+"/silk.png") != File.binread(dir+"/silk-restored.png")
<< "PASS independent moving cloth, static center and exact restoration"
