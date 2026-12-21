use core/codec/media
use core/codec/image/png
GC.enable

# Use small interior patches of the sculpture. Exact frame restoration
# alone cannot catch the wrong color, or light affecting only the walls.
-> patch_mean(frame,x,y)
  rgb = [0,0,0]
  9.times ->(j)
    9.times ->(i)
      at = ((y+j-4)*1920+x+i-4)*4
      3.times ->(k) rgb[k] += frame[at+k]
  rgb.map ->(v) v / 81

-> samples(path)
  frame = png_decode(File.binread(path)).rgba
  raise "Expected 1080p gallery" if frame.size != 1920*1080*4
  [patch_mean(frame,890,749),patch_mean(frame,1264,348),patch_mean(frame,292,503),patch_mean(frame,1200,350)]

dir = argv()[0]
ref = samples(dir+"/gallery-direct.png")
lit = samples(dir+"/gallery.png")
<< "Porcelain [ref[0]] to [lit[0]] and [ref[1]] to [lit[1]]. Panel [ref[2]] to [lit[2]]."
raise "Missing warm bounce" if lit[0][0]-ref[0][0] < 60 || lit[0][0]-lit[0][2] < 45
raise "Missing cool bounce" if lit[1][2]-ref[1][2] < 60 || lit[1][2]-lit[1][0] < 45
raise "Direct panel changed" if (lit[2][0]-ref[2][0]).abs > 5 || ref[2][0] < 150
<< "PASS gallery color transfer and unchanged direct wall illumination"

# This shadowed fold receives very little of the first blue reflection.
# A global gain increase would also brighten the exposed porcelain.
twice = samples(dir+"/two.png")
four = samples(dir+"/four.png")
<< "Inside fold, one [lit[3]], two [twice[3]], four [four[3]]"
raise "Missing secondary reflection" if twice[3][2]-lit[3][2] < 25 || twice[3][2]-twice[3][0] < 20
raise "Unstable transport" if (four[3][2]-twice[3][2]).abs > 10
raise "Exposed surface overlit" if (four[1][2]-lit[1][2]).abs > 10
raise "Wall gained energy" if (four[2][0]-ref[2][0]).abs > 5
<< "PASS secondary light reaches the fold and later bounces converge"
