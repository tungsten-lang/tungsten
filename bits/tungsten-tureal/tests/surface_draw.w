# Compare the actual color, three RGBA16F planes, every RG32F hit, and
# work counts across two traversal orders. Strips wrap over both axes.
use ../lib/tureal
GC.enable

-> render(s,name)
  f = s.irradiance
  file = "build/surface-"+name+".png"
  ccall("w_tu_begin",0x102930ff)
  s.render(~1.25,0,0,~30.0)
  raise "Capture" if !ccall("w_tu_capture",file)
  ccall("w_tu_end")
  raise "Inadequate geometry" if f.triangles == 0 || f.calls == 0 || f.material_binds <= 0
  [File.binread(file),f.surface_snapshot,f.path_snapshot,f.calls,f.triangles,f.voxels,f.updated_paths]

-> compare(s,name)
  f = s.irradiance
  f.invalidate
  f.specialize = false
  f.grouped = false
  first = render(s,name+"-individual")
  raise "Unexpected variant" if f.specialized != 0
  separate = f.material_binds
  f.invalidate
  f.specialize = true
  f.grouped = true
  second = render(s,name+"-grouped")
  raise "Unused variant" if f.specialized == 0 || f.specialized > f.calls
  raise "Non-segmented draw" if name == "ring" && f.specialized == f.calls
  raise "Rebound every draw" if f.material_binds >= separate
  raise "Changed image or work [name]" if first != second
  << "PASS [name] [f.calls] draws, [separate] to [f.material_binds] material binds, [f.triangles] triangles"

-> segmented(s,slot,color)
  9.times ->(i)
    # Mix single and separated ranges at each layer.
    s.mesh.block(i%3-1,-~0.25,i / 3-1,~0.78,~0.89+(i%4)*~0.53,~0.88,color)
    s.mesh.segment_bounds(true)
  s.mesh.upload(slot)
  node = s.add(slot)
  node.vertex_tags = true
  node.scale = ~1.3
  node.yaw = ~0.47
  node

raise "Window" if !ccall("w_tu_open","Surface submission",640,480,true)
begin
  s = Tureal:Scene.new(640,480,"assets/shaders")
  s.camera.reset(0,0,~8.0)
  s.shadow_quality(512)
  f = s.irradiance
  f.cached = true
  f.gain(~0.85)
  f.iterations(2)
  # Coplanar meshes with different colors test depth tie ordering.
  a = segmented(s,0,0xeca722ff)
  b = segmented(s,1,0x31aaffff)
  f.region(0,1,0,~0.25)
  compare(s,"ties")
  original = f.surface_snapshot
  # Swapping colors at the same depth must affect the tie winner,
  # regardless of whether the backend accepts equality on depth.
  s.nodes.delete(a)
  s.nodes.push(a)
  compare(s,"reordered")
  raise "Empty depth test" if f.surface_snapshot == original
  # Interleave a general material, non-segmented instances, and a
  # textured segmented draw. Their uniforms and vertex arrays must reset.
  s.mesh.taper(0,0,0,~0.5,0,~2.3,8,0x46e7beff)
  s.mesh.upload(2)
  group = s.instances(0,2)
  5.times ->(i) group.instance(i-2,0,-~2.1,~0.72,~0.54*i)
  s.model(0,"assets/models/cutter.obj").place(~2.7,~0.6,~1.5)
  c = segmented(s,3,0x69ce92fc)
  c.place(-~2.4,0,~2.5)
  c.texture = s.material(1,"assets/materials/rocky_terrain_02")
  c.strength = ~0.62
  # Place geometry along both entering strips, including the corner.
  s.add(0).place(-14,0,2)
  s.add(1).place(0,0,14)
  s.add(3).place(-15,0,15)
  s.night = ~0.6
  f.extended = true
  f.sky([~0.08,~0.36,~0.75],[~0.22,~0.33,~0.41])
  f.region(0,1,0,~0.25,true)
  compare(s,"ring")
  f.region(-4,1,4,~0.25,true)
  live = render(s,"diagonal")
  raise "Unexercised strips" if !f.scrolled
  f.specialize = false
  f.grouped = false
  f.invalidate
  full = render(s,"full")
  3.times ->(i) raise "Strip mismatch [i]" if live[i] != full[i]
  s.instancing = false
  f.region(0,1,0,~0.2)
  compare(s,"fractional")
  # A replacement in the stock slot may use the entire GLSL interface.
  # Neither the variant nor old uniforms may survive a successful reload.
  stock = f.surface_snapshot
  fragment = s.fragment_text("assets/shaders/land.fs")
  other = fragment.split("storeSurface(diffuse,n,emissive)").join("storeSurface(vec3(1.,0.,1.),n,emissive)")
  s.fragment_source(1,other)
  render(s,"replacement")
  raise "Stale variant" if f.specialized != 0 || stock == f.surface_snapshot
  s.shader(1,"assets/shaders/world.vs","assets/shaders/land.fs")
  render(s,"reload")
  raise "Variant reload" if f.specialized == 0 || f.surface_snapshot != stock
  << "PASS custom fragment, reload and original surfaces"
  s.close
ensure
  ccall("w_tu_close")
