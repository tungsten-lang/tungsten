# Compare live edits with rebuilding every vertex of each dirty chunk.
use ../game/coast
GC.enable

-> snapshot(coast,name)
  path = "build/patch-[name].png"
  ccall("w_tu_begin",0x0d3444ff)
  coast.draw(~2.73)
  ok = ccall("w_tu_capture",path)
  ccall("w_tu_end")
  raise "capture" if !ok
  File.binread(path)

-> compare(a,b,label)
  raise "base geometry [label]" if a.triangles != b.triangles
  raise "stream geometry [label]" if a.stream_triangles != b.stream_triangles
  raise "pixel mismatch [label]" if snapshot(a,"live") != snapshot(b,"full")
  raise "visibility [label]" if a.scene.submitted != b.scene.submitted || a.scene.casters != b.scene.casters
  a.sectors.each_with_index ->(sector,j)
    ref = b.sectors[j]
    raise "ground bounds [label]" if sector.ground.visible && sector.ground.bounds != ref.ground.bounds
    raise "prop bounds [label]" if sector.props.visible && sector.props.bounds != ref.props.bounds

raise "window" if !ccall("w_tu_open","Cell updates",960,540,true)
begin
  live = Tidelight:Coast.new(Tureal:Scene.new(960,540,"assets/shaders"),"assets")
  full = Tidelight:Coast.new(Tureal:Scene.new(960,540,"assets/shaders"),"assets")
  full.patches = false
  grid = Tureal:Grid.new(64,64)
  16.times ->(z)
    16.times ->(x)
      i = grid.index(24+x,24+z)
      grid.tiles[i] = (x+2*z)%7 == 0 ? "f" : "g"
      grid.heights[i] = (x+z)%3
  [live,full].each ->(coast)
    coast.scene.camera.reset(~31.5,~31.5,~8.0)
    coast.build(grid,nil,true)
    raise "cold geometry" if coast.uploaded != coast.triangles
    coast.settle
    raise "missing detail" if coast.stream_triangles <= 0
  compare(live,full,"initial")
  sent = 0
  copied = 0
  rebuilt = 0
  # Height only, holes, nonempty to empty props, wind, tide, and
  # changes to both ends of a chunk and both sides of its boundary.
  changes = [[31,31,"g",3],[31,31,".",0],[32,31,"=",0],[31,31,"~",0],
    [32,32,"B",2],[33,32,"P",0],[32,32,"s",0],[31,31,"f",1],
    [39,39,".",0],[24,24,".",0],[32,32,"M",3],[32,32,"g",2]]
  changes.each_with_index ->(edit,j)
    i = grid.index(edit[0],edit[1])
    grid.tiles[i] = edit[2]
    grid.heights[i] = edit[3]
    [live,full].each ->(coast)
      coast.build(grid,nil,true,j%2 == 1)
    raise "unexpected upload [j]" if live.uploaded >= full.uploaded || live.rebuilt != full.rebuilt
    sent += live.uploaded
    copied += live.copied
    raise "copy accounting [j]" if full.copied != 0 || live.uploaded+live.copied > full.uploaded
    rebuilt += full.uploaded
    compare(live,full,"edit [j]")
  [live,full].each ->(coast)
    coast.focus(grid,0)
    coast.settle
    raise "stale fine detail" if coast.stream_triangles != 0
  compare(live,full,"overview")
  raise "upload reduction" if sent*5 >= rebuilt || copied == 0 || sent+copied >= rebuilt
  << "PASS [changes.size] edits at both detail levels, matching images, bounds and triangle counts, [sent] built and [copied] copied of [rebuilt] triangles"
  live.scene.close
  full.scene.close
ensure
  ccall("w_tu_close")
