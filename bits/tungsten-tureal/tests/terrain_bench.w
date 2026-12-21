# Build with --release. Timing excludes editor history and disk I/O.
use ../game/coast
use ../game/scenery

-> report(label, samples)
  ordered = samples.sort
  n = ordered.size
  p50 = ordered[n / 2]
  p95 = ordered[(n - 1) * 95 / 100]
  << "[label] ([n] samples) p50 [p50] ms   p95 [p95] ms"

# The same brush path in both directions. Alternate build policies in
# blocks, always starting from the same heights and residency. Times cover
# CPU work through GL submission. They exclude rendering and GPU fences.
-> sculpt(coast,grid,label)
  times = [[],[]]
  totals = [0,0]
  copied = 0
  draws = []
  [0,1,1,0].each_with_index ->(mode,trial)
    coast.patches = mode == 1
    42.times ->(j)
      i = grid.index(18 + (j < 21 ? j : 41-j),25)
      grid.heights[i] = (grid.heights[i] + (j < 21 ? 1 : 3)) % 4
      start = ccall("w_tu_time")
      coast.build(grid,nil,true)
      times[mode].push((ccall("w_tu_time") - start)*1000)
      totals[mode] += coast.uploaded
      copied += coast.copied if mode == 1
      edge = i%8 == 0 || i%8 == 7
      raise "unexpected dirty terrain" if coast.rebuilt != (edge ? 2 : 1)
      geometry = [coast.triangles,coast.stream_triangles]
      if trial == 0
        draws.push(geometry)
      else
        raise "Geometry changed [j]" if draws[j] != geometry
  report("[label] whole chunks",times[0])
  report("[label] changed cells",times[1])
  << "[label] regenerated [totals[1]], copied [copied] of [totals[0]] triangles"
  raise "No geometry savings" if totals[1]*4 >= totals[0]
  coast.patches = true

raise "window" if !ccall("w_tu_open","Terrain benchmark",1280,720,true)
begin
  scene = Tureal:Scene.new(1280,720,"assets/shaders")
  coast = Tidelight:Coast.new(scene,"assets")
  level = Tidelight:Island.new(64,64,30)
  grid = level.grid
  kinds = ["g","f","g","g","^","g","f","g"]
  i = 0
  while i < grid.count
    grid.tiles[i] = kinds[(i + i / 64 * 5) % 8]
    grid.heights[i] = (i / 256 + i % 64 / 4) % 3
    i += 1
  coast.focus(grid,0)
  start = ccall("w_tu_time")
  coast.build(grid,nil,true)
  << "Cold build [coast.triangles] triangles in [(ccall("w_tu_time") - start)*1000] ms"
  ["Overview","Close"].each ->(view)
    scene.camera.reset(~31.5,~31.5,~8.0) if view == "Close"
    coast.settle
    sculpt(coast,grid,view)
    samples = []
    65.times ->(j)
      start = ccall("w_tu_time")
      scene.camera.turn(~0.023)
      ccall("w_tu_begin",0x0d3444ff)
      coast.draw(~3.0)
      ccall("w_tu_capture","build/[view].png") if j == 0
      ccall("w_tu_end")
      samples.push((ccall("w_tu_time") - start) * 1000) if j >= 5
    report(view,samples)
    << "[scene.submitted] visible-pass triangles, [scene.casters] shadow-pass triangles"
  # Compare both detail policies on the same chart, poses and camera.
  coast.focus(grid,0)
  scenery = Tidelight:Scenery.new(scene,nil)
  grid.count.times ->(j)
    level.props[j] = Tidelight:Prop.new("mill",j%24,75)
  encoded = level.encode
  raise "dense chart" if Tidelight:Island.load_text(encoded).encode != encoded
  start = ccall("w_tu_time")
  scenery.sync(coast,level,nil,true,nil)
  << "Placed [scenery.visible] mills in [(ccall("w_tu_time")-start)*1000] ms"
  reference = 0
  ["full","auto"].each ->(mode)
    scene.lod_enabled = mode == "auto"
    coast.settle
    samples = []
    65.times ->(j)
      start = ccall("w_tu_time")
      scenery.animate(j*~0.015)
      ccall("w_tu_begin",0x0d3444ff)
      coast.draw(~3.0)
      ccall("w_tu_capture","build/mills-[mode].png") if j == 0
      ccall("w_tu_end")
      samples.push((ccall("w_tu_time")-start)*1000) if j >= 5
    report("Animated mills [mode]",samples)
    raise "too many draws" if scene.calls > 140
    << "[scene.submitted] triangles in [scene.calls] color calls, [scene.casters] triangles in [scene.shadow_calls] shadow calls"
    if mode == "full"
      reference = scene.submitted
      raise "missing full detail" if reference < 800000 || scene.placements(0) != 8192
    else
      raise "missing detail or reduction" if scene.submitted*2 >= reference || scene.placements(1) != 8192
  << "PASS all 4096 animated mills visible in both detail modes"
ensure
  ccall("w_tu_close")
