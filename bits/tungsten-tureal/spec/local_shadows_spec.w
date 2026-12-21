use ../lib/local_shadows

atlas = Tureal:LocalShadows.new(0)
a = Tureal:Light.new(5,[1,1,1],10,20).place(1,2,3)
b = Tureal:Light.new(6,[0,1,1]).place(-1,0,4).emitter(~0.2)
grid = Tureal:LightGrid.new([a])
raise "disabled" if atlas.plan(grid,[b],true) != []
atlas.resolution(128)
raise "layout" if atlas.plan(grid,[b],true) != [0,1] || atlas.columns != 4 || atlas.pixels != 128
atlas.publish
raise "uncached" if atlas.plan(grid,[b],true) != [0,1]
atlas.cached = true
atlas.plan(grid,[b],true)
atlas.publish
a.place(3,4,1)
b.aim(-1,0,0)
raise "turn" if atlas.plan(grid,[b],true) != []
b.place(1,0,4)
raise "move" if atlas.plan(grid,[b],true) != [1]
atlas.publish
b.emitter(~0.35)
raise "casing" if atlas.plan(grid,[b],true) != [1]
atlas.publish
raise "replace" if atlas.plan(Tureal:LightGrid.new([a]),[b],true) != [0]
atlas.invalidate
raise "geometry" if atlas.plan(grid,[b],true) != [0,1]
atlas.publish
raise "bypass" if atlas.plan(grid,[b],false) != [] || atlas.pixels != 0
atlas.publish
raise "resume" if atlas.plan(grid,[b],true) != [0,1]
atlas.publish
atlas.track(1,2,~7.5,~0.2)
raise "partial dirty" if atlas.plan(grid,[b],true) != [0,1]
raise "positive Z" if atlas.affected([0,0,0,4],[0,0,2,~0.1]) != 16
raise "corner" if atlas.affected([0,0,0,4],[2,-2,2,~0.1]) != 25
raise "inside sphere near its edge" if atlas.affected([0,0,0,4],[~0.92,0,0,1]) != 63
raise "outside face behind lamp" if atlas.affected([0,0,0,4],[~1.1,0,0,1]) != 61
raise "too far" if atlas.affected([0,0,0,4],[4,4,0,~0.1]) != 0
atlas.publish
raise "leaving caster" if atlas.plan(grid,[b],true) != [0,1]
atlas.publish
raise "settled" if atlas.plan(grid,[b],true) != []
lamp = [0,0,0,4]
raise "inside" if atlas.faces_for(lamp,[-1,-1,-1,1,1,1]) != 63
raise "xy seam" if atlas.faces_for(lamp,[1,-2,0,2,-1,0]) != 9
raise "behind" if atlas.faces_for(lamp,[-1,-1,-4,1,1,-3]) != 32
raise "outside" if atlas.faces_for(lamp,[3,3,0,5,5,1]) != 0
raise "border" if atlas.faces_for(lamp,[~2.02,0,~1.9,~2.03,1,2]) != 17
atlas.layered = true
atlas.plan(grid,[b],true)
atlas.publish
atlas.invalidate_bounds([1,0,8,2,1,9])
raise "static change" if atlas.plan(grid,[b],true) != [1]
atlas.publish
raise "static repeat" if atlas.plan(grid,[b],true) != []
atlas.publish
atlas.track_box([1,0,8,2,1,9])
raise "animated box" if atlas.plan(grid,[b],true) != [1] || atlas.masks[1] != 16
2.times ->
  atlas.publish
  atlas.track_box([1,0,8,2,1,9])
  raise "repeat box" if atlas.plan(grid,[b],true) != [1] || atlas.masks[1] != 16
atlas.publish
raise "leaving box" if atlas.plan(grid,[b],true) != [1] || atlas.masks[1] != 16
atlas.publish
raise "settled box" if atlas.plan(grid,[b],true) != []
atlas.layered = false
b.place(20,0,4)
close = Tureal:LightGrid.new(Array.new(7,a))
atlas.plan(close,[b],true)
atlas.publish
atlas.track(3,4,1,~0.1)
atlas.plan(close,[b],true)
raise "Expected seven nearby lamps [atlas.masks]" if atlas.masks != Array.new(7,63)+[0]
atlas.publish
atlas.plan(close,[b],true)
raise "Lost departure mask" if atlas.masks != Array.new(7,63)+[0]
atlas.publish
raise "Prior mask leaked" if atlas.plan(close,[b],true) != []
atlas.resolution(256)
grid = Tureal:LightGrid.new(Array.new(256,a))
raise "max" if atlas.plan(grid,Array.new(12,b),true).size != 268 || atlas.columns != 41 || atlas.pixels != 64
raise "bounds" if atlas.pixels*atlas.columns > 4096
[-1,6,10].each ->(r)
  failed = false
  begin
    b.emitter(r)
  rescue error
    failed = true
  raise "emitter radius" if !failed
failed = false
begin
  atlas.resolution(512)
rescue error
  failed = true
raise "bad quality" if !failed
<< "PASS local shadow atlas size, fixed positions, rotation, motion, invalidation and emitter radius"

# Dirty regions cover every selected cube face. Extra tiles are
# allowed only within the fourfold area budget.
atlas = Tureal:LocalShadows.new(0)
atlas.cached = true
atlas.auto_layers = true
atlas.resolution(128)
atlas.track_box([99,99,99,101,101,101])
atlas.plan(grid,[],true)
raise "Automatic memory cap" if atlas.using_layers
grid = Tureal:LightGrid.new(Array.new(22,a))
atlas.plan(grid,[],true)
raise "Animation missing" if !atlas.using_layers || atlas.regions.size != 1
atlas.publish
atlas.track_box([99,99,99,101,101,101])
atlas.plan(grid,[],true)
raise "Distant casters" if atlas.regions.size != 0
atlas.publish
atlas.track(0,0,0,~0.2)
atlas.plan(grid,[],true)
raise "Automatic release" if atlas.using_layers
atlas.layered = true
atlas.plan(grid,[],true)
atlas.publish
lights = []
30.times ->(i) lights.push(Tureal:Light.new(2,[1,1,1]).place(10*i,0,0))
grid = Tureal:LightGrid.new(lights)
atlas.plan(grid,[],true)
atlas.publish
[0,4,8,26,29].each ->(k) atlas.track(10*k+1,0,0,~0.01)
indices = atlas.plan(grid,[],true)
raise "Sparse" if indices != [0,4,8,26,29] || atlas.regions.size < 2
covered = {}
atlas.regions.each ->(rect)
  raise "Bounds" if rect[0] < 0 || rect[1] < 0 || rect[2] > atlas.columns || rect[3] > atlas.columns
  (rect[1]..rect[3]-1).each ->(v)
    (rect[0]..rect[2]-1).each ->(u)
      id = v*atlas.columns+u
      covered[id] = true
indices.each ->(i) raise "Omitted tile" if !covered[i*6]
raise "Overcopy" if covered.size > 4*indices.size
atlas.filter(~0.12,640)
raise "Local disk" if atlas.soft_radius != ~0.12 || atlas.boundary != 640
failed = false
begin
  atlas.filter(-1)
rescue error
  failed = true
raise "Radius" if !failed
<< "PASS automatic layers, memory cap, sparse coverage and filter controls"
