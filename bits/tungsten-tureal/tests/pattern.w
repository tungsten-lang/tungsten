use ../lib/tureal
use core/raster
GC.enable

-> verify(image,x,y,r,g,b,a)
  data = image.rgba
  i = 4*(image.width*y+x)
  raise "Pixel [x],[y] was [data[i]] [data[i+1]] [data[i+2]] [data[i+3]]" if data[i] != r || data[i+1] != g || data[i+2] != b || data[i+3] != a

raise "Context" if !ccall("w_tu_open","Procedural maps",320,200,true)
begin
  s = Tureal:Scene.new(320,200,"assets/shaders")
  root = "build/pattern-"+Random.uuid.to_s
  File.mkdir_p(root)
  stem = root+"/island"
  raster = Raster.new(16,16,0x3366cc)
  128.times ->(i) raster.pixels[i] = 0xd06020
  raster.write_png(stem+".0.png")
  Raster.new(32,16,0x004400).write_png(stem+".3.png")
  body = "#version 330\nvoid mainImage(out vec4 color, in vec2 p){\n"
  body += "if(iFrame==3 && p.x<8.)discard;\n"
  body += "color=texture(iChannel0,p/iResolution.xy);\n"
  body += "if(p.x>8.) color=vec4(iTime,texture(iChannel3,p/iResolution.xy).g,iMouse.x/255.,iChannelResolution\[3\].x/255.);\n"
  body += "if(p.y<2.) color=vec4(iTimeDelta,iFrameRate/255.,float(iFrame)/255.,1.)+texture(iChannel2,vec2(0.));\n}"
  File.write(stem+".glsl",body)
  rejected = false
  begin
    s.pattern(stem+".glsl",8192)
  rescue error
    rejected = true
  raise "Invalid resolution" if !rejected
  map = s.pattern(stem+".glsl",16)
  rejected = false
  begin
    s.pattern(stem+".glsl",32,5,1)
  rescue error
    rejected = true
  raise "Overlapping pattern" if !rejected
  raise "Mip chain" if s.texture_info(0).count != 5 || map.channels != ["16 x 16","","","32 x 16"]
  map.mouse = [71,0,0,0]
  map.render(~1.0,~0.25,2)
  map.bake(root+"/one.png")
  a = png_decode(File.binread(root+"/one.png"))
  verify(a,3,3,208,96,32,255)
  verify(a,3,12,51,102,204,255)
  verify(a,12,4,255,68,71,32)
  verify(a,7,15,64,4,2,255)
  map.resize(32)
  map.render(~0.0,~0.5,3)
  map.bake(root+"/two.png")
  b = png_decode(File.binread(root+"/two.png"))
  raise "Resize" if b.width != 32 || s.texture_info(0).count != 6
  verify(b,3,3,0,0,0,0)
  verify(b,14,4,0,68,142,32)
  rejected = false
  begin
    map.bake(root+"/one.png")
  rescue error
    rejected = true
  raise "Overwrote existing art" if !rejected
  s.close
  << "PASS mainImage origin, channels, time, pointer, resize, mipmaps, discard, alpha and PNG"
ensure
  ccall("w_tu_close")
