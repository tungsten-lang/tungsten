# Same-device comparisons avoid imposing one GPU's rounding on another.
use ../game/coast

-> capture(coast, name)
  path = "build/renderer-[name].png"
  ccall("w_tu_begin",0x0d3444ff)
  coast.draw(~3.0)
  ok = ccall("w_tu_capture",path)
  ccall("w_tu_end")
  raise "capture [name]" if !ok
  File.binread(path)

raise "window" if !ccall("w_tu_open","Renderer regression",1280,720,true)
begin
  scene = Tureal:Scene.new(1280,720,"assets/shaders")
  coast = Tidelight:Coast.new(scene,"assets")
  grid = Tureal:Grid.new(49,41,"g")
  grid.tiles[grid.index(8,8)] = "B"
  coast.build(grid,nil,true)
  raise "initial chunks" if coast.rebuilt != 42
  coast.build(grid,nil,true)
  raise "redundant upload" if coast.rebuilt != 0 || coast.uploaded != 0
  grid.tiles[grid.index(7,7)] = "."
  coast.build(grid,nil,true)
  raise "shore cache" if coast.rebuilt != 3
  retained = coast.triangles
  scene.camera.reset(~7.0,~7.0,~7.0)
  frame = capture(coast,"partial")
  triangles = scene.submitted
  casters = scene.casters
  scene.culling = false
  reference = capture(coast,"all")
  raise "frustum culling changed frame" if frame != reference
  raise "ineffective culling" if triangles == 0 || triangles >= scene.submitted / 2
  raise "ineffective light culling" if casters == 0 || casters >= scene.casters
  << "PASS shadow pass submitted [casters] of [scene.casters] triangles"
  << "PASS identical image with [triangles] of [scene.submitted] triangles submitted"
  scene.culling = true

  # Both scenes deliberately use the same local resource IDs.
  other = Tureal:Scene.new(1280,720,"assets/shaders")
  fresh = Tidelight:Coast.new(other,"assets")
  fresh.build(grid,nil,true)
  other.camera.reset(~7.0,~7.0,~7.0)
  raise "rebuild mismatch" if fresh.triangles != retained || capture(fresh,"fresh") != frame
  fresh.build(Tureal:Grid.new(4,5),nil,true)
  raise "retired chunks" if fresh.triangles != 0 || other.nodes.size != 10
  raise "two scenes produced the same output" if capture(fresh,"empty") == frame
  other.close
  other.close
  raise "scene release damaged surviving scene" if capture(coast,"survivor") != frame
  << "PASS shoreline update, full rebuild, map shrink, independent scene release"

  [512,1024,4096,2048].each ->(size)
    scene.shadow_quality(size)
    view = capture(coast,"shadow-[size]")
    raise "shadow restore" if size == 2048 && view != frame
  scene.camera.pan(180,-60)
  4.times ->(n)
    scene.camera.turn(~1.570796327)
    scene.culling = false
    full = capture(coast,"full-turn")
    scene.culling = true
    raise "turn [n]" if capture(coast,"turn") != full
  bar = Tureal:Grid.new(10,8)
  bar.tiles[33] = "g"
  bar.tiles[34] = "s"
  bar.tiles[35] = "R"
  scene.camera.reset(~4.0,~3.0,~5.0)
  coast.build(bar,nil,true)
  low = capture(coast,"low")
  coast.build(bar,nil,true,true)
  raised = capture(coast,"high")
  raise "tide did not change" if low == raised || coast.rebuilt != 1
  coast.build(bar,nil,true)
  raise "ebb" if low != capture(coast,"ebb")
  failed = false
  begin
    scene.pixels(2,10,8,ByteArray.new(79))
  rescue error
    failed = true
  raise "bad upload" if !failed || low != capture(coast,"retained")
  # The packed shore map includes a two-tile apron on every edge.
  [[-1,0,1,1,4],[0,12,1,1,4],[13,11,2,1,8],[1,1,2,2,4],[2,2,0,1,0]].each ->(r)
    rejected = false
    begin
      scene.update_pixels(2,r[0],r[1],r[2],r[3],ByteArray.new(r[4]))
    rescue error
      rejected = true
    raise "invalid update" if !rejected
  raise "rejected write damaged shore" if low != capture(coast,"protected")
  scene.pixels(2,10,8,ByteArray.new(80),0,false)
  values = ByteArray.new(15)
  expected = ByteArray.new(80)
  15.times ->(j)
    values[j] = j%2 == 0 ? 255 : 112
    expected[(1+j / 3)*10+4+j%3] = values[j]
  scene.update_pixels(2,4,1,3,5,values)
  rect = capture(coast,"odd")
  scene.pixels(2,10,8,expected,0,false)
  raise "odd width update" if rect != capture(coast,"odd-full")
  scene.pixels(2,10,8,ByteArray.new(80))
  rejected = false
  begin
    scene.update_pixels(2,0,0,1,1,ByteArray.new(1))
  rescue error
    rejected = true
  raise "stale mipmaps" if !rejected
  raise "missing water field" if low == capture(coast,"open-sea")
  << "PASS animated shoreline, two tides, single-level regions and rejected pixel data"
  scene.close
  << "PASS shadow targets and rotated culling"
ensure
  ccall("w_tu_close")
