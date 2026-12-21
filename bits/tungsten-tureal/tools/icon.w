# Render the application icon from the same lighthouse mesh used in-game.
use ../lib/tureal
use ../game/lighthouse

raise "window" if !ccall("w_tu_open","Lighthouse",1024,1024,true)
begin
  s = Tureal:Scene.new(1024,1024,"assets/shaders")
  s.sun = [-~0.72,~0.92,~0.61]
  c = s.camera
  c.reset(~0.0,~0.0,~2.45)
  c.pan(0,-354)
  m = s.mesh
  Tidelight:Lighthouse.draw(m,0,0,0,true)
  m.taper(0,-~0.17,0,~0.78,~0.54,~0.21,8,0x133948ff)
  m.taper(0,-~0.32,0,~0.9,~0.73,~0.16,8,0x116274ff)
  m.upload(0)
  s.add(0)
  ccall("w_tu_begin",0x06192aff)
  ccall("w_tu_halo",512,484,630,0x249e9aff,0x09203400)
  x = 512
  y = c.project_y(0,~1.49,0)
  ccall("w_tu_halo",x,y,490,0xffbc4ec0,0xf3953100)
  19.times ->(j)
    a = j * ~2.39996
    r = 195 + (j * 133) % 245
    px = x + Math.cos(a) * r
    py = y + Math.sin(a) * r
    if py > 100 && py < 884
      size = j % 4 == 0 ? 14 : 5
      ccall("w_tu_line",px - size,py,px + size,py,4,0xffde91ff)
      ccall("w_tu_line",px,py - size,px,py + size,4,0xffde91ff)
  60.times ->(j)
    dy = j * ~0.48
    alpha = 75 - j
    ccall("w_tu_line",x - 512,y + dy,x + 512,y - dy,3,0xffcb6100 + alpha)
    ccall("w_tu_line",x - 512,y - dy,x + 512,y + dy,3,0xffcb6100 + alpha)
  s.render(~0.0,0,0,6)
  ccall("w_tu_halo",x,y,164,0xffca36ff,0xffa40c00)
  ccall("w_tu_halo",x,y,70,0xfffff7ff,0xffed7800)
  ccall("w_tu_disk",x,y,19,0xffffd4ff)
  raise "export" if !ccall("w_tu_capture","build/lighthouse.png")
  ccall("w_tu_end")
  s.close
ensure
  ccall("w_tu_close")
