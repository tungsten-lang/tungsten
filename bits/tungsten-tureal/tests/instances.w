use ../lib/tureal
use ../game/crew

# The instanced path applies model and camera transforms in two shader
# operations. Allow subpixel rasterization differences from CPU matrix fusion.
-> squared_error(a,b,n) (u8[] u8[] i64) i64
  total = 0
  i = 0
  while i < n
    d = a[i] - b[i]
    total += d*d
    i += 1
  total

-> capture(scene, label)
  path = "build/group-" + label + ".png"
  ccall("w_tu_begin",0x142734ff)
  scene.render(~0.0,0,0,~35.0)
  ok = ccall("w_tu_capture",path)
  ccall("w_tu_end")
  raise "capture" if !ok
  File.read_bytes(path)

raise "window" if !ccall("w_tu_open","Instancing",1280,720,true)
begin
  s = Tureal:Scene.new(1280,720,"assets/shaders")
  s.mesh.block(0,-~0.1,0,18,~0.1,18,0x80848cff)
  s.mesh.upload(0)
  s.add(0)
  s.mesh.taper(0,0,0,~0.4,~0.2,~0.7,7,0xe56c3bff)
  s.mesh.upload(1)
  cones = s.instances(0,1)
  s.load_model(0,"assets/models/cutter.obj")
  boats = s.instances(1,0,true)
  boats.place(~0.5,0,~0.5)
  100.times ->(j)
    x = (j%10 - 5) * ~1.5
    z = (j/10 - 5) * ~1.5
    cones.instance(x,0,z,~0.7 + ~0.04*(j%6),j*~0.09)
    boats.instance(x,~0.3,z,~0.53,j*~0.13)
  s.camera.reset(0,0,~22.0)
  # First imported placement has zero yaw. Check scale, per-instance
  # translation and parent translation against the source model box.
  source = s.model_bounds(0)
  box = boats.bounds(0)
  source.each_with_index ->(v,j)
    expected = v*~0.53+(j%3 == 1 ? ~0.3 : -~7.0)
    raise "Imported world bounds" if (box[j]-expected).abs > ~0.0001
  fast = capture(s,"instanced")
  usage = s.instance_stats
  raise "Instance ranges missing" if usage[1] < 100 || usage[2] < 1 || usage[3] < 1
  s.reserve_instances(0)
  raise "Independent buffers" if capture(s,"uncached") != fast || s.instance_stats[1] != 0
  s.reserve_instances(99)
  raise "Too large" if capture(s,"oversize") != fast || s.instance_stats[1] != 0
  s.reserve_instances(100)
  raise "Wrapped ranges" if capture(s,"wrapped") != fast || s.instance_stats[5] < 1
  s.reserve_instances(8192)
  total = s.submitted
  raise "batch calls [s.calls] / [s.shadow_calls]" if s.calls != 3 || s.shadow_calls != 3
  s.instancing = false
  slow = capture(s,"reference")
  raise "fallback [s.calls]" if s.calls != 201 || s.submitted != total
  a = png_decode(fast).rgba
  b = png_decode(slow).rgba
  raise "instancing changed image" if a.size != b.size || squared_error(a,b,a.size) > a.size
  << "PASS [s.calls] to 3 calls, [total] triangles"
  s.instancing = true
  s.camera.zoom(~0.25)
  close = capture(s,"cull")
  raise "instance culling" if s.submitted >= total || s.submitted < 12
  s.culling = false
  raise "culling changed visible image" if capture(s,"all") != close
  s.remove_group(0)
  s.remove_group(1)
  s.release_model(0)
  capture(s,"retired")
  raise "group retirement" if s.calls != 1 || s.nodes.size != 1
  s.mesh.block(1,0,0,~0.25,~0.25,~0.25,0xffcc55ff)
  segment = s.mesh.segment_bounds
  raise "Segment bounds [segment]" if segment != [~0.875,~0.0,-~0.125,~1.125,~0.25,~0.125]
  raise "Empty segment" if s.mesh.segment_bounds != nil
  s.mesh.upload(2,true)
  arms = s.instances(64,2)
  arms.instance(0,0,0)
  arms.instance(2,0,0)
  failed = false
  begin
    arms.bounds(2)
  rescue error
    failed = true
  raise "Invalid index" if !failed
  before = capture(s,"upright")
  ray = Tureal:Sightline.new(1,~0.05,0,0)
  raise "initial pick" if arms.pick(ray,6,0)[0] != 0
  arms.pivot(0,0,0,0,0,1,~1.570796326795)
  box = arms.bounds(1)
  raise "Pivot bounds" if (box[0]-~1.75).abs > ~0.0001 || (box[4]-~1.125).abs > ~0.0001
  rotated = capture(s,"rotated")
  raise "pivot did not render" if rotated == before || s.calls != 2 || s.shadow_calls != 2
  raise "stale ray" if arms.pick(ray,6,0) != nil
  next_ray = Tureal:Sightline.new(~1.9,~0.05,0,0)
  hit = arms.pick(next_ray,6,0)
  raise "pivot pick" if hit == nil || hit[0] != 1 || (hit[1]-~1.125).abs > ~0.0001
  raise "terrain occlusion" if arms.pick(next_ray,6,~1.2) != nil
  arms.pivot(0,0,0,0,0,1,0)
  raise "pivot reset" if capture(s,"restored") != before
  << "PASS posed instances, nearest triangle selection and ground occlusion"
  s.close
  << "PASS per-instance culling, group and model release"

  # One weighted mesh, with independent poses and orientations across
  # the crowd. Compare with a separate model matrix for every actor.
  s = Tureal:Scene.new(1280,720,"assets/shaders")
  s.camera.reset(0,0,~29.0)
  s.mesh.block(0,-~0.1,0,33,~0.1,33,0x80a69bff)
  s.mesh.upload(0)
  s.add(0)
  actor = Tidelight:Mariner.new(s,1,false)
  actor.node.visible = false
  groups = []
  8.times ->(i)
    group = s.batch(1)
    groups.push(group)
    actor.move(~0.5,i / ~8.0,~1.0)
    group.skin(actor.node.pose)
    128.times ->(j)
      k = j*8+i
      group.instance(k%32-~15.5,0,k / 32-~15.5,~0.91,k*~0.04)
  fast = capture(s,"crowd")
  s.reserve_instances(0)
  raise "Pose upload" if capture(s,"crowd-original") != fast
  s.reserve_instances(8192)
  total = s.submitted
  raise "expected 8 poses and floor" if s.calls != 9 || s.shadow_calls != 9 || total < 1000000
  s.instancing = false
  slow = capture(s,"crowd-reference")
  raise "missing actors [s.calls]" if s.calls != 1025 || s.submitted != total
  a = png_decode(fast).rgba
  b = png_decode(slow).rgba
  mse = squared_error(a,b,a.size).to_f / a.size
  raise "skinned instancing mismatch [mse]" if mse > ~4.0
  s.instancing = true
  groups.each_with_index ->(group,i)
    actor.move(~0.6,i / ~8.0 + ~0.25,~1.0)
    group.skin(actor.node.pose)
  raise "stale pose" if capture(s,"crowd-next") == fast
  << "PASS 1024 characters, 8 poses, [total] triangles, 1025 to [s.calls] color calls, mean squared error [mse]"
  s.close

  # Same endpoints, count and group id. A partial key would reuse the
  # previous draw when just the middle instance changes.
  s = Tureal:Scene.new(1280,720,"assets/shaders")
  s.mesh.block(0,0,0,~0.8,~1.0,~0.8,0x89ccbfff)
  s.mesh.upload(0)
  s.camera.reset(0,0,~7.0)
  s.reserve_instances(6)
  row = s.batch(0)
  images = []
  [0,1,0].each_with_index ->(z,j)
    row.clear_instances
    row.instance(-2,0,0)
    row.instance(0,0,z)
    row.instance(2,0,0)
    images.push(capture(s,"middle-[j]"))
  raise "Reused stale interior" if images[0] == images[1] || images[0] != images[2]
  stats = s.instance_stats
  raise "Transform accounting [stats]" if stats != [6,3,3,3,576,1]
  << "PASS byte-exact independent uploads, bounded rollover, interior changes and oversized fallback"
  s.close
ensure
  ccall("w_tu_close")
