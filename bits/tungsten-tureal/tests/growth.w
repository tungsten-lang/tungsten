# Time generation separately from uploading. Keep a bytewise record of
# the vertices, normals and colors for comparisons between release builds.
use ../game/coast
GC.enable

+ Drafts
  -> new(@file)

  -> store(slot,draft)
    data = draft[0]
    raise "Incomplete draft" if data.size == 0 || data.size%108 != 0
    raise "Cannot record" if @file.write(data) != data.size

-> profile(mesh,writer,name,&)
  samples = []
  triangles = 0
  27.times ->(j)
    start = ccall("w_tu_thread_time")
    128.times ->(i)
      x = i%16
      z = i / 16
      y = ~0.24+~0.27*(i%4)
      yield x,y,z,i+128*(j%3)
    elapsed = (ccall("w_tu_thread_time")-start)*1000
    samples.push(elapsed) if j >= 4
    mesh.recorder = j < 3 ? writer : nil
    triangles += mesh.upload(21)
  << "[name] [triangles / 27] triangles per set of 128, median [samples.sort[11]] ms"

raise "Expected output path" if argv().size != 1
raise "Window" if !ccall("w_tu_open","Procedural detail",640,360,true)
begin
  scene = Tureal:Scene.new(640,360,"assets/shaders")
  m = scene.mesh
  wilds = Tidelight:Wilds.new(m)
  File.open(argv()[0],"wb") ->(file)
    writer = Drafts.new(file)
    profile(m,writer,"Spruce") ->(x,y,z,i)
      wilds.spruce(x+~0.1,y,z-~0.05,~0.69+~0.16*(i%4),i,i%2 == 0)
    profile(m,writer,"Meadow") ->(x,y,z,i) wilds.meadow(x,y,z,i)
    profile(m,writer,"Crag") ->(x,y,z,i) wilds.crag(x,y,z,~0.572,~1.23,i,i%2 == 1)
    profile(m,writer,"Bank") ->(x,y,z,i) wilds.bank(x,z,i%3-1,i%3 == 1 ? 1 : 0,i,i%2 == 0)
    profile(m,writer,"Taper") ->(x,y,z,i) m.taper(x,y,z,~0.055,~0.042,~0.27,6,0x714b33ff)
    profile(m,writer,"Block") ->(x,y,z,i) m.block(x,0,z,~1.0,y-~0.07,~1.0,0x957867ff)
  scene.close
ensure
  ccall("w_tu_close")
