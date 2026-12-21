use ../lib/tureal
GC.enable

# Preview a cooked primitive in a unit sphere. Keep the placement fixed
# and orbit the eye so a change in angle requests a different cut.
args = argv()
hidden = args.size == 3 && args[1] == "--capture"
raise "Usage: preview-mesh file.tmg or preview-mesh file.tmg --capture directory" if !hidden && args.size != 1
raise "Window" if !ccall("w_tu_open","Tureal   /   Mesh preview",1120,720,hidden)
begin
  ui = Tureal:Hud.new
  scene = Tureal:Scene.new(ui.w,ui.h,"assets/shaders")
  scene.fragment(3,"tools/preview-mesh.fs")
  pages = scene.mesh_pages(args[0],16,383,3).batch
  pages.stream([524288,pages.tree.max_page].max) if !hidden
  root = pages.tree.nodes.last
  center = root[5]
  raise "No spatial extent" if root[6] <= 0
  pages.scale = ~1.0 / root[6]
  pages.place(-center[0]*pages.scale,-center[1]*pages.scale,-center[2]*pages.scale)
  eye = Tureal:Lens.new(0,0,3,0,0,0,42)
  angle = ~0.52
  pitch = ~0.18
  distance = ~3.2
  mode = 2
  names = ["Root mesh","Clusters","Streamed surface"]
  stems = ["root","clusters","streamed"]
  if hidden
    File.mkdir_p(args[2])
    mode = 0
  while hidden || (!ccall("w_tu_quit") && !ccall("w_tu_key",256))
    ui.read
    if !hidden
      dt = [ccall("w_tu_dt"),~0.1].min
      pages.multi_draw(!pages.multidraw) if ccall("w_tu_key",298)
      mode = 0 if ccall("w_tu_key",49)
      mode = 1 if ccall("w_tu_key",50)
      mode = 2 if ccall("w_tu_key",51)
      angle += dt if ccall("w_tu_down",262)
      angle -= dt if ccall("w_tu_down",263)
      pitch += dt if ccall("w_tu_down",265)
      pitch -= dt if ccall("w_tu_down",264)
      pitch = [[pitch,-~1.56].max,~1.56].min
      distance = [[distance-~0.16*ccall("w_tu_wheel"),~0.2].max,~10.0].min
    radial = distance*Math.cos(pitch)
    eye.look(radial*Math.sin(angle),distance*Math.sin(pitch),radial*Math.cos(angle),0,0,0,42)
    pages.colors = mode == 1
    pages.update(eye,ui.w,ui.h,mode == 0 ? ~1.0e20 : ~1.0,hidden ? pages.capacity : 12)
    ccall("w_tu_begin",0x08141cff)
    scene.view(~0.0,eye)
    ui.cap(28,26,"TUREAL    /    MESH PREVIEW",0xf2bf67ff)
    ui.text(27,52,names[mode],32,0xfff6daff,2)
    count = pages.drawn == 1 ? "1 cluster" : "[pages.drawn] clusters"
    ui.text(28,100,"Triangles    [pages.triangles] / [pages.covered]",18,0xc5dcddff)
    ui.text(28,126,"[count] drawn",18,0xc5dcddff)
    ui.text(28,152,"[pages.resident] of [pages.tree.count] resident",18,0xc5dcddff)
    if hidden
      raise "Capture failed" if !ccall("w_tu_capture",args[2]+"/"+stems[mode]+".png")
      << "[names[mode]]   [count]   [pages.triangles] / [pages.covered] triangles"
      mode += 1
    else
      method = pages.colors ? "Tint per page" : (pages.multidraw ? "Multi-draw" : "Individual")
      ui.text(28,178,"[method]    /    [scene.calls] calls",18,0xc5dcddff)
      ui.text(28,204,"GPU pool    [pages.buffer_bytes / 1024] KiB",18,0xc5dcddff)
      ui.text(28,ui.h-42,"1  Root      2  Clusters      3  Streamed      F9  Multi-draw      Arrows  Orbit      Wheel  Zoom      Esc  Exit",17,0xc5dcddff)
    ccall("w_tu_end")
    break if hidden && mode == 3
  scene.close
ensure
  ccall("w_tu_close")
