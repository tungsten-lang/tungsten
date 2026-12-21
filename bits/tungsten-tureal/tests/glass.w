use ../lib/tureal
GC.enable

-> capture(film,lens,name)
  frame = u8[480*320*4]
  ccall("w_tu_begin",0x000000ff)
  film.render(~0.0,lens,0,0,~24.0)
  raise "Readback" if !ccall("w_tu_read_rgba",frame)
  raise "No capture" if !ccall("w_tu_capture","build/glass-"+name+".png")
  ccall("w_tu_end")
  frame

-> delta(a,b) (u8[] u8[]) i64
  sum = 0 ## i64
  i = 0 ## i64
  while i < a.size
    sum += (a[i]-b[i]).abs
    i += 1
  sum

raise "Window" if !ccall("w_tu_open","Glass",480,320,true)
begin
  scene = Tureal:Scene.new(480,320,"assets/shaders")
  scene.shadow_quality(512)
  scene.transparency_layers(3)
  scene.sea_level = -20
  film = scene.film("assets/shaders")
  film.shadows = false
  film.shafts = false
  film.bloom = false
  film.antialias(false)
  lens = Tureal:Lens.new(0,0,5,0,0,0,50)
  m = scene.mesh
  40.times ->(i)
    x = (i-20)*~0.32
    c = i%2 == 0 ? 0xe7ecdfff : 0x151921ff
    m.quad([x,-5,-2],[x+~0.32,-5,-2],[x+~0.32,5,-2],[x,5,-2],c)
  m.upload(0)
  scene.add(0)
  panes = []
  [0xff291eff,0x1259ffff].each_with_index ->(color,i)
    m.quad([-2,-1,0],[2,-1,0],[2,1,0],[-2,1,0],color)
    m.upload(i+1)
    pane = scene.add(i+1).coverage("blend",~0.5,true)
    pane.yaw = i == 0 ? ~0.43 : -~0.43
    pane.opacity = ~0.64
    pane.glass(1,1,1)
    panes.push(pane)
  a = panes[0]
  b = panes[1]
  cross = capture(film,lens,"cross")
  scene.nodes[1] = b
  scene.nodes[2] = a
  reverse = capture(film,lens,"reverse")
  raise "Order changed output [delta(cross,reverse)]" if delta(cross,reverse) != 0
  scene.crop_glass = false
  raise "Crop mismatch" if delta(cross,capture(film,lens,"full")) != 0
  scene.crop_glass = true
  # The nearer color must switch sides even within one draw pair.
  left = (160*480+180)*4
  right = (160*480+300)*4
  << "Crossing red/blue [cross[left]]/[cross[left+2]] and [cross[right]]/[cross[right+2]]"
  raise "Wrong front pane" if cross[left] <= cross[left+2] || cross[right+2] <= cross[right]
  scene.transparency_layers(nil)
  raise "Automatic glass" if delta(cross,capture(film,lens,"auto")) != 0
  scene.transparency_layers(1)
  front = capture(film,lens,"nearest")
  a.visible = false
  blue = capture(film,lens,"blue")
  a.visible = true
  b.visible = false
  red = capture(film,lens,"red")
  3.times ->(channel)
    raise "Layer budget" if front[left+channel] != red[left+channel] || front[right+channel] != blue[right+channel]
  b.visible = true
  scene.transparency_layers(2)
  panes.each ->(p)
    p.clear_glass
    p.transmission = false
  raise "Explicit ordering for ordinary alpha" if delta(cross,capture(film,lens,"ordinary")) != 0
  b.visible = false
  scene.transparency_layers(nil)
  a.glass(1,1,1)
  a.opacity = ~0.12
  plain = capture(film,lens,"plain")
  a.glass(1,1,1,~1.0,~0.62)
  raise "IOR one" if delta(plain,capture(film,lens,"unity")) != 0
  a.glass(1,1,1,~1.52,~0.62)
  bent = capture(film,lens,"slab")
  << "Refraction delta [delta(plain,bent)]"
  raise "No displacement" if delta(plain,bent) < 500000
  scene.crop_glass = false
  raise "Refraction guard" if delta(bent,capture(film,lens,"uncropped")) != 0
  a.glass(~0.0001,~0.15,~1.0,~1.52,~0.62)
  dyed = capture(film,lens,"dyed")
  raise "No glass color" if delta(bent,dyed) < 100000
  a.opacity = ~0.0
  clear = capture(film,lens,"clear")
  a.visible = false
  raise "Zero alpha" if delta(clear,capture(film,lens,"empty")) != 0
  a.visible = true
  a.opacity = ~0.42
  m.quad([-6,-5,2],[6,-5,2],[6,5,2],[-6,5,2],0x63f48eff)
  m.upload(3)
  scene.add(3)
  wall = capture(film,lens,"wall")
  a.visible = false
  raise "Foreground" if delta(wall,capture(film,lens,"wall-only")) != 0
  << "PASS intersecting panes, reversed order, nearest layer, ordinary alpha, crop, unity IOR, refraction, absorption and opaque Z"
  scene.close
ensure
  ccall("w_tu_close")
