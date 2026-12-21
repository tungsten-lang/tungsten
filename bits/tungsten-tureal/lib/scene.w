use camera
use mesh
use material
use maps
use pattern
use gltf
use gltf_skin
use resident_maps
use local_shadows
use cloud_layer
use irradiance
use reflection
use ray_tracing
use hardware
use pages
use mesh_pages
use detail
use film
in Tureal

# Immutable stages are shared until eviction or context close. The
# counters cover material programs, including depth and velocity.
+ ShaderStages
  ro :resident, :bytes, :hits, :compiled, :links, :evicted

  -> new
    counts = ccall("w_tu_stage_counts")
    @resident = counts[0]
    @bytes = counts[1]
    @hits = counts[2]
    @compiled = counts[3]
    @links = counts[4]
    @evicted = counts[5]

  -> .clear
    ccall("w_tu_clear_stages")

+ CausticBeam
  ro :lamp, :nodes, :distance, :gain, :tolerance, :size
  rw :key

  -> new(@lamp,@nodes,@distance,@gain,@tolerance,@size)
    @key = nil

+ Node
  rw :x, :y, :z, :scale, :yaw, :visible, :casts, :texture, :shader
  rw :tiling, :strength, :replace_material, :triplanar, :opacity
  rw :transmission
  ro :optics

  # RGB transmittance at unit optical density. Alpha controls both
  # coverage and dye density. Thickness is the slab width in world units.
  -> glass(red,green,blue,ior = ~1.0,thickness = ~0.0)
    raise "Invalid slab" if !(ior >= 1 && ior <= 4 && thickness >= 0 && thickness <= 1000)
    values = [red,green,blue].map ->(v)
      raise "Invalid glass filter" if !(v >= 0 && v <= 1)
      Math.log([~0.00000001,v].max)
    @scene.prepare_glass
    @transmission = true
    @solid_glass = false
    @optics = values+[~1.0 / ior,thickness]
    self

  # The Metal path traces closed, outward-wound surfaces. The RGB
  # arguments are transmission after one world unit inside the material.
  -> solid_glass(red,green,blue,ior = ~1.5)
    glass(red,green,blue,ior)
    @solid_glass = true
    self

  -> clear_glass
    @solid_glass = false
    @optics = nil
    self
  rw :subject, :reflects, :probe_visible, :primary_visible, :vertex_tags, :local_caster
  rw :light_index, :moving_caster, :page_row
  ro :group, :pose, :rig, :detail, :slot

  -> new(@scene, @handle, @slot, @shader, @imported, @group = -1)
    reset_motion()
    @detail = nil
    @page_row = 0
    @placed = 0
    @placement_revision = 0
    @trace_visible = true
    @trace_material = nil
    @solid_glass = false
    @metal_program = 0
    @metal_controls = nil
    @trace_casts = nil
    @texture = -1
    @replace_material = false
    @triplanar = false
    @mode = -1
    @cutoff = ~0.5
    @two_sided = false
    @tiling = ~1.0
    @strength = ~1.0
    @opacity = ~1.0
    @transmission = false
    @optics = nil
    @pose = nil
    @subject = false
    @reflects = true
    @probe_visible = true
    @primary_visible = true
    @vertex_tags = false
    @rig = nil
    @x = ~0.0
    @y = ~0.0
    @z = ~0.0
    @scale = ~1.0
    @yaw = ~0.0
    @visible = true
    @casts = true
    @local_caster = true
    @light_index = -1
    @moving_caster = false

  # Stable across draw sorting, culling and different camera passes.
  -> reset_motion
    @motion_id = @scene.next_motion_id

  -> place(@x, @y, @z)
    self

  -> coverage(mode,cutoff = ~0.5,two_sided = false)
    value = ["auto","opaque","mask","blend","add"].index(mode)
    raise "Unknown coverage mode" if value == nil
    raise "Negative alpha cutoff" if cutoff < 0
    @mode = value - 1
    @cutoff = cutoff
    @two_sided = two_sided
    self

  -> skin(@pose)
    @detail = nil if @pose != nil
    self

  -> lod(slot,below)
    raise "Configure detail before adding instances" if @placed != 0
    raise "Detail meshes must be static" if @pose != nil || @rig != nil
    if @imported
      raise "Load both models before configuring detail" if !@scene.rigs.has_key?(@slot) || !@scene.rigs.has_key?(slot)
      raise "Expected a static alternate model" if @scene.rigs[slot] != nil
    elsif slot < 0 || slot >= 65536
      raise "Invalid mesh slot"
    @detail = Detail.new(@slot) if @detail == nil
    @detail.add(slot,below)
    self

  -> forget_model(id)
    @detail = nil if @imported && @detail != nil && @detail.slots.include?(id)

  -> mesh_slot(slot)
    raise "Expected a procedural mesh" if @imported
    @slot = slot
    @detail = nil

  -> prepare(perspective = false)
    if @detail != nil
      c = @scene.camera
      @detail.prepare(@scale.abs*c.height / c.span,@scene.lod_enabled && !perspective) if @group < 0 || @placed > 0

  -> source?(id)
    @imported && @slot == id

  -> bind_rig(@rig)
    skin(@rig == nil ? nil : Pose.new(@rig).update)

  -> animate(index,seconds,looping = true)
    skin(@rig.sample(index,seconds,looping))

  -> socket(id,x = 0,y = 0,z = 0)
    p = @pose.socket(id,x,y,z)
    si = Math.sin(@yaw)
    co = Math.cos(@yaw)
    [@x+@scale*(co*p[0]+si*p[2]),@y+@scale*p[1],@z+@scale*(co*p[2]-si*p[0])]

  -> clear_instances
    @placement_revision += 1
    @detail.clear if @detail != nil
    @placed = 0
    ccall("w_tu_clear_instances",@handle,@group)

  -> instance(x,y,z,scale = ~1.0,yaw = ~0.0)
    @placed = ccall("w_tu_instance",@handle,@group,x,y,z,scale,yaw)
    @detail.place(scale) if @detail != nil
    @placed

  -> insert_instance(index,x,y,z,scale = ~1.0,yaw = ~0.0)
    raise "Invalid insertion index" if @group < 0 || index < 0 || index > @placed
    @placed = ccall("w_tu_insert_instance",@handle,@group,index,x,y,z,scale,yaw)
    @detail.insert(index,scale) if @detail != nil
    @placed

  # Preserve batch order, the shared pivot and per-placement LOD history.
  # As with instance(), the owner invalidates any cached caster bounds.
  -> replace_instance(index,x,y,z,scale = ~1.0,yaw = ~0.0)
    raise "Invalid instance index" if @group < 0 || index < 0 || index >= @placed
    ccall("w_tu_replace_instance",@handle,@group,index,x,y,z,scale,yaw)
    @detail.replace(index,scale) if @detail != nil
    @placement_revision += 1

  -> static_instances(parts)
    raise "Expected a shared static mesh" if @group < 0 || @detail != nil
    @placed = ccall("w_tu_static_instances",@handle,@group,parts)
    @placement_revision += 1

  -> pivot(x,y,z,ax,ay,az,angle)
    raise "Expected a rotation axis" if ax == 0 && ay == 0 && az == 0
    ccall("w_tu_pose",@handle,@group,x,y,z,ax,ay,az,angle)
    @placement_revision += 1

  -> pick(ray,top,limit)
    return nil if !@visible || (@group >= 0 && @placed == 0)
    return hit(@slot,ray,top,limit,nil,0) if @detail == nil
    prepare()
    best = nil
    @detail.active.each ->(level)
      result = hit(@detail.slots[level],ray,top,limit,@detail.choices,level)
      if result != nil
        best = result
        limit = result[1]
    best

  -> hit(slot,ray,top,limit,choices,level)
    i = ccall("w_tu_hit",@handle,@group,slot,@imported,@x,@y,@z,@scale,@yaw,ray.x,ray.z,ray.dx,ray.dz,top,limit,@pose == nil ? nil : @pose.palette,choices,level)
    return nil if i < 0
    [i,ccall("w_tu_hit_height",@handle,@group)]

  rw :trace_visible, :trace_casts

  # Optional material overrides for shaders that generate their own
  # colors or UVs. Projection 0 uses interpolated mesh coordinates.
  -> ray_material(mirror,glow,color = [1,1,1],projection = 0,texture = nil,tile = nil)
    raise "Invalid ray material" if mirror < 0 || mirror > 1 || glow < 0 || color.size != 3 || color.min < 0
    raise "Invalid projection" if ![0,1,2,3].include?(projection)
    @trace_material = [mirror,glow,color.dup,projection,texture,tile]
    self

  # The Metal hook receives a fresh local-space vertex each frame.
  # Controls belong to the node. Instances share the resulting mesh.
  -> metal_deform(path,controls = [0,0,0,0])
    @metal_program = path == nil ? 0 : @scene.hardware.program(path)
    metal_controls(controls)

  -> metal_controls(values)
    raise "Expected four Metal controls" if values.size != 4
    @metal_controls = values.dup
    self

  -> trace_geometry
    return if !@visible || !@trace_visible || (@group >= 0 && @placed == 0)
    casts = @trace_casts == nil ? @casts : @trace_casts
    mask = (@primary_visible ? 1 : 0) + (casts ? 2 : 0) + 4
    if @optics != nil
      mask += 128 if @solid_glass
      @scene.beams.each_with_index ->(beam,i)
        mask += 8 << i if beam.nodes.include?(self)
    if @detail == nil
      trace_slot(@slot,mask,nil,0)
    else
      prepare(true)
      @detail.active.each ->(level) trace_slot(@detail.slots[level],mask,@detail.choices,level)

  -> trace_slot(slot,mask,choices,level)
    m = @trace_material
    palette = @pose == nil ? nil : @pose.palette
    map = m == nil || m[4] == nil ? @texture : m[4]
    tile = m == nil || m[5] == nil ? @tiling : m[5]
    ok = ccall("w_tu_metal_node",@handle,@group,slot,@imported,@x,@y,@z,@scale,@yaw,palette,
      @page_row,mask,map,tile,@mode,@cutoff,@opacity,@optics,@replace_material,
      m == nil ? 0 : m[0],m == nil ? 0 : m[1],m == nil ? 0 : m[3],
      m == nil ? 1 : m[2][0],m == nil ? 1 : m[2][1],m == nil ? 1 : m[2][2],choices,level,@metal_program,@motion_id,@metal_controls)
    raise "Cannot trace mesh [slot]" if !ok

  -> draw(shadow, culling)
    return 0 if !@visible || (shadow && !@casts) || (@group >= 0 && @placed == 0)
    return submit(@slot,shadow,culling,nil,0) if @detail == nil
    total = 0
    @detail.active.each ->(level)
      total += submit(@detail.slots[level],shadow,culling,@detail.choices,level)
    total

  # Cached faces share a fixed silhouette across zoom and camera changes.
  -> local_depth(cached)
    return 0 if @group >= 0 && @placed == 0
    cached ? submit(@slot,true,true,nil,0) : draw(true,true)

  -> animated_caster?()
    @moving_caster || @scene.deformed?(@shader)

  # Use the same full-detail pose, placement and deformation envelope
  # as the depth pass. The atlas also keeps the previous footprint.
  -> track_caster(atlas)
    return if !@casts || !@local_caster || atlas.quality == 0 || !atlas.cached
    count = @group >= 0 ? @placed : 1
    count.times ->(k)
      b = bounds(k)
      atlas.track_box(b) if b != nil

  -> ray_geometry(index,color,mirror,emission)
    palette = @pose == nil ? nil : @pose.palette
    ccall("w_tu_ray_add",@handle,index,@group,@slot,@imported,@x,@y,@z,@scale,@yaw,palette,
      color[0],color[1],color[2],mirror,emission)

  # Like cached shadow faces, the volume is independent of camera LOD.
  -> voxelize
    return 0 if @group >= 0 && @placed == 0
    submit(@slot,false,true,nil,0)

  # A count change covers inserts and appends. Same-length edits and
  # the shared pivot also change the placement revision.
  -> air_pose(time)
    return nil if !@visible || (@group >= 0 && @placed == 0)
    # Pose.update refills the same palette. Never compare pose objects
    # by identity. Identical bone matrices can still reuse coverage.
    bones = @pose == nil ? nil : @pose.palette.map(->(row) row.dup)
    program = @scene.air_deformation(@shader,@vertex_tags)
    alpha = @texture < 0 ? nil : ccall("w_tu_alpha_revision",@handle,@texture)
    material = @imported ? ccall("w_tu_model_revision",@handle,@slot) : nil
    [@x,@y,@z,@scale,@yaw,@slot,@shader,@opacity,@mode,@placed,@placement_revision,
      bones,program,@vertex_tags,program == nil ? nil : time,@texture,alpha,@tiling,@strength,
      @cutoff,@replace_material,@triplanar,@two_sided,material,@transmission,@optics]

  -> gpu_coverage?(skins)
    @transmission || @mode >= 2 || @vertex_tags || @scene.deformed?(@shader) || (skins && @pose != nil) ||
      ccall("w_tu_air_needs_mask",@handle,@slot,@imported,@mode,@texture)

  # Cap per-instance work on large groups. The tagged wind shader has
  # no explicit displacement envelope, so use a full refresh for it.
  -> air_boxes
    count = @group < 0 ? 1 : @placed
    return nil if count > 8 || @vertex_tags
    result = []
    count.times ->(i)
      b = bounds(i)
      return nil if b == nil
      result.push(b)
    result

  # A nil mask selects the GPU atlas. Rigid retained triangles may still
  # contribute their original 16-bit static masks on the CPU.
  -> block_air(scene,mask,region,time = ~0.0)
    raise "Occluder belongs to another scene" if scene != @scene
    return if !@visible || (@group >= 0 && @placed == 0)
    palette = @pose == nil ? nil : @pose.palette
    if mask == nil
      program = @scene.air_deformation(@shader,@vertex_tags)
      flags = (@replace_material ? 256 : 0)+(@triplanar ? 512 : 0)+(@vertex_tags ? 8192 : 0)
      ok = ccall("w_tu_cover_air",@handle,@group,@slot,@imported,@x,@y,@z,@scale,@yaw,
        palette,@shader,program == nil ? nil : program[0],time,flags,@texture,@mode,@cutoff,@tiling,@strength,
        @transmission ? @opacity : nil,@optics)
    else
      ok = ccall("w_tu_block_air",@handle,mask,@group,@slot,@imported,@x,@y,@z,@scale,@yaw,
        region[0],region[1],region[2],region[3],palette)
    raise "Cannot sample air blocker. Check the mesh, material and joint palette" if !ok

  # World bounds of the same full-detail placement used by cached passes.
  -> bounds(index = 0)
    ccall("w_tu_bounds",@handle,@group,index,@slot,@imported,@x,@y,@z,@scale,@yaw,@pose == nil ? nil : @pose.palette,@shader)

  # Freeze the exact transforms used for rendering a procedural batch.
  -> snapshot(target)
    return if !@visible || (@group >= 0 && @placed == 0)
    raise "Only static procedural meshes can be exported" if @imported || @pose != nil || @detail != nil || @scene.deformed?(@shader)
    count = @group >= 0 ? @placed : 1
    count.times ->(k)
      world = ccall("w_tu_world",@handle,@group,k,@x,@y,@z,@scale,@yaw)
      target.place(@slot,world)

  -> submit(slot,shadow,culling,choices,level)
    surface = (@replace_material ? 256 : 0) + (@triplanar ? 512 : 0)
    surface += 2048 if @subject
    surface += 8192 if @vertex_tags
    surface += 262144 if @transmission
    # An emissive mesh or a scattering volume can query the shadow
    # of the moving source it follows. Zero in the high bits means none.
    surface += (@light_index+1) << 14 if @light_index >= 0 && @light_index < 12
    ccall("w_tu_draw", @handle, slot, @shader, @texture, @imported, @x, @y, @z, @scale, @yaw, shadow, culling, @tiling, @strength, @group, surface, @mode, @cutoff, @two_sided,@opacity,@pose == nil ? nil : @pose.palette,choices,level,@motion_id,@page_row,@optics)

+ Scene
  ro :nodes, :camera, :mesh, :submitted, :casters, :shadow_size
  rw :solid_sun, :sun_radius, :sun_boundary
  rw :clouds
  rw :solid_camera
  ro :solid_draws, :solid_triangles
  ro :solid_calls, :shared_corners
  ro :calls, :shadow_calls, :transparent, :reused, :shadow_reused
  ro :lights, :rigs
  ro :light_grid, :local_shadows, :irradiance, :reflection, :rays, :hardware
  ro :upload, :shader_dir, :beams
  ro :resident_maps
  rw :share_maps
  ro :shadow_ms, :color_ms
  rw :depth_timings
  rw :night
  rw :instancing, :lod_enabled
  rw :sun, :culling, :cell_culling, :receiver_height, :sea_level, :channel_view
  rw :view_nodes
  # A single opaque background at the head of the main camera list.
  rw :backdrop, :late_backdrop, :measure_backdrop
  ro :backdrop_samples

  -> new(width, height, shader_dir)
    @shader_dir = shader_dir
    @has_glass = false
    @crop_glass = true
    @weighted = false
    @offscreen_refraction = false
    @beams = []
    @cache_caustics = false
    @receiver_only = false
    @focus_updates = 0
    @glass_layers = 4
    @ordered = false
    @motion_id = 0
    @camera = Orbit.new(width, height)
    @nodes = []
    @handle = ccall("w_tu_scene")
    @hardware = Hardware.new(self,@handle)
    @rays = RayTracing.new(self,@handle)
    @upload = MapUpload.new(@handle)
    @resident_maps = ResidentMaps.new
    @share_maps = false
    @mesh = Mesh.new(@handle)
    @culling = true
    @cell_culling = false
    @solid_sun = false
    @solid_camera = true
    @solid_draws = 0
    @solid_triangles = 0
    @sun_radius = ~0.0
    @sun_boundary = ~0.0
    @clouds = nil
    @cloud_projection = nil
    @solid_calls = 0
    @shared_corners = 0
    @view_nodes = nil
    @backdrop = nil
    @late_backdrop = false
    @measure_backdrop = false
    @backdrop_samples = -1
    @instancing = true
    @lod_enabled = true
    @groups = {}
    @lights = []
    @light_grid = LightGrid.new([])
    @local_shadows = LocalShadows.new(@handle)
    @irradiance = Irradiance.new(@handle)
    @reflection = Reflection.new(@handle)
    @rigs = {}
    @night = ~0.0
    @free_group = 0
    @receiver_height = nil
    @sea_level = -~10000.0
    @channel_view = 0
    @shadow_size = 2048
    @sun_revision = nil
    @sun_cached = false
    @partial_sun = true
    @sun_edits = []
    @sun_pixels = 0
    @sun_key = nil
    @shadow_ms = ~0.0
    @depth_timings = nil
    @panorama_ready = nil
    @color_ms = ~0.0
    @submitted = 0
    @casters = 0
    @reused = 0
    @shadow_reused = 0
    @transparent = 0
    @sun = [-~0.65, ~0.9, ~0.32]
    @materials = []
    @deformations = {}
    @reflect_animation = false
    begin
      shader(0, shader_dir + "/world.vs", shader_dir + "/shadow.fs")
      shader(1, shader_dir + "/world.vs", shader_dir + "/land.fs")
      shader(2, shader_dir + "/world.vs", shader_dir + "/ocean.fs")
    rescue error
      close()
      raise error

  -> next_motion_id
    @motion_id += 1
    @motion_id

  # Entries hold the exact visible matrix list for one instanced draw.
  # A zero budget selects the independent raylib upload path.
  -> reserve_instances(count)
    raise "Invalid transform reserve" if type(count) != "Int" || count < 0 || count > 65536
    ccall("w_tu_reserve_instances",@handle,count)

  -> instance_stats
    ccall("w_tu_instance_stats",@handle)

  -> stationary(lamps)
    return if lamps.size == 0 && @light_grid.count == 0
    candidate = LightGrid.new(lamps)
    candidate.upload(@handle)
    @light_grid = candidate

  # The size only affects shading. Keep the bins and depth maps intact.
  -> source_size(index,factor)
    raise "Invalid stationary lamp" if index < 0 || index >= @light_grid.count
    raise "Invalid light source size" if !(factor >= 0 && factor <= 16)
    raise "Light size upload failed" if !ccall("w_tu_fixed_width",@handle,index,factor)
    @light_grid.spreads[index] = factor.to_f

  rw :crop_glass, :offscreen_refraction, :cache_caustics, :receiver_only
  ro :focus_updates
  ro :weighted

  -> weighted_transparency(enabled = true)
    prepare_glass() if enabled
    @weighted = enabled

  # Replace the set with a single light, or disable the whole set with nil.
  -> caustics(lamp,nodes = [],distance = 1,size = 256,gain = ~1.0,tolerance = ~0.25)
    beam = lamp == nil ? nil : prepare_beam(0,lamp,nodes,distance,size,gain,tolerance)
    ccall("w_tu_beam_limit",@handle,0)
    @beams = []
    @beams.push(beam) if beam != nil

  # Each projector owns its illuminant, receiver and optical geometry.
  -> add_caustic(lamp,nodes,distance,size = 256,gain = ~1.0,tolerance = ~0.25)
    raise "Up to four caustic lights" if @beams.size >= 4
    @beams.push(prepare_beam(@beams.size,lamp,nodes,distance,size,gain,tolerance))

  -> prepare_beam(index,lamp,nodes,distance,size,gain,tolerance)
    raise "Caustics require a spotlight narrower than 180 degrees" if !(lamp.outer > ~0.0001 && lamp.outer < 1)
    raise "Invalid caustic target" if !(distance > ~0.08 && distance <= lamp.range && tolerance > 0 && gain >= 0)
    raise "Invalid caustic map size" if type(size) != "Int" || size < 32 || size > 1024
    prepare_glass()
    nodes.each ->(node)
      raise "Caustic caster belongs to another scene" if !@nodes.include?(node)
    path = @shader_dir+"/caustic"
    raise "Caustic program or target" if !ccall("w_tu_caustic",@handle,index,size,File.read(path+".vs"),File.read(path+".fs"),File.read(path+"_receive.fs"))
    CausticBeam.new(lamp,nodes.dup,distance,gain,tolerance,size)

  -> project_caustics(beam,index,time)
    light = beam.lamp
    d = light.direction
    p = light.color
    key = nil
    if @cache_caustics
      key = [light.x,light.y,light.z,d.dup,p.dup,beam.nodes.map(->(node) node.air_pose(time))]
      return if beam.key == key
    beam.key = nil
    ccall("w_tu_beam_begin",@handle,index,light.x,light.y,light.z,d[0],d[1],d[2],
      p[0]*beam.gain,p[1]*beam.gain,p[2]*beam.gain,light.inner,light.outer,light.range,beam.distance,beam.tolerance)
    ccall("w_tu_pass",@handle,false,@instancing,false,0,nil)
    begin
      @materials.each ->(id) ccall("w_tu_bind",@handle,id,time,@sun[0],@sun[1],@sun[2],@sea_level,0,@night,@lights.size)
      beam.nodes.each ->(node)
        node.voxelize if node.visible
      ccall("w_tu_beam_focus",@handle,index)
      @focus_updates += 1
      beam.key = key
    ensure
      ccall("w_tu_finish",@handle,false)
      ccall("w_tu_target_end")

  ro :glass_layers

  -> peel_pixels(copy = false)
    ccall("w_tu_peel_pixels",@handle,copy)

  -> transparency_layers(count)
    if count == nil
      @ordered = false
      @glass_layers = 4
      return
    raise "Choose 1 to 8 layers" if type(count) != "Int" || count < 1 || count > 8
    @glass_layers = count
    @ordered = true
    prepare_glass()

  -> prepare_glass
    return if @has_glass
    raise "Cannot load glass composite" if !ccall("w_tu_glass",@handle,fragment_text(@shader_dir+"/glass.fs"))
    @has_glass = true

  -> shadow_quality(size)
    raise "Unsupported shadow resolution" if ![512,1024,2048,4096].include?(size)
    @shadow_size = size

  -> invalidate_geometry
    @rays.invalidate
    @beams.each ->(beam) beam.key = nil
    @sun_key = nil
    @reflection.invalidate
    @local_shadows.invalidate
    @irradiance.invalidate

  # A changed caster invalidates the single directional map. The lamp
  # atlas can retain faces outside the union of old and new footprints.
  -> invalidate_casters(previous,current)
    if previous == nil || current == nil
      invalidate_geometry()
      return
    if @sun_key != nil
      @sun_edits += previous+current
      @sun_key = nil if @sun_edits.size > 64
    @reflection.invalidate
    @irradiance.invalidate
    previous.each ->(box) @local_shadows.invalidate_bounds(box)
    current.each ->(box) @local_shadows.invalidate_bounds(box)

  # Submit both footprints when a caster moves or changes shape.
  # For a reversible switch between two unmodified meshes, pass the same
  # variant id and destination level for both the old and new bounds.
  -> invalidate_bounds(box,variant = nil,full = false)
    return if box == nil
    raise "Invalid geometry bounds" if box.size != 6 || !(box[0] <= box[3] && box[1] <= box[4] && box[2] <= box[5])
    @local_shadows.invalidate_bounds(box)
    @irradiance.invalidate_bounds(box,variant,full)
    @reflection.invalidate

  -> vertex_source(path)
    source = File.read(path)
    marker = "#include \"wind.glsl\""
    return source if !source.include?(marker)
    source.split(marker).join(File.read(@shader_dir+"/wind.glsl"))

  -> fragment_text(fs)
    # Resolve just the engine's lighting libraries. Shared chart fragments
    # compiled from reviewed source never read or expand includes.
    source = File.read(fs)
    body = source
    ["local.glsl","sun.glsl","irradiance.glsl","field.glsl","visibility.glsl","reflection.glsl","paths.glsl","swell.glsl","clouds.glsl","layer_air.glsl","rays.glsl"].each ->(library)
      marker = "#include \"[library]\""
      body = body.split(marker).join(File.read(@shader_dir+"/"+library)) if body.include?(marker)
    body

  -> shader(id, vs, fs)
    body = fragment_text(fs)
    vertex = vs == nil ? nil : vertex_source(vs)
    ok = ccall("w_tu_fragment",@handle,id,vertex,body)
    raise "Could not compile [vs] / [fs]" if !ok
    @sun_key = nil if id == 0
    @local_shadows.invalidate if id == 0
    if id == 0 && vs == @shader_dir+"/world.vs" && fs == @shader_dir+"/shadow.fs"
      # Preserve the complete vertex program for identical wind and depth.
      solid = "// TUREAL_SOLID_SUN"
      if body.include?(solid)
        ccall("w_tu_sun_program",@handle,vertex,body.split(solid).join("#define TUREAL_SOLID_SUN 1"))
      solid = "// TUREAL_SOLID_LOCAL"
      if body.include?(solid)
        ccall("w_tu_local_program",@handle,vertex,body.split(solid).join("#define TUREAL_SOLID_LOCAL 1"))
    # Compile the static grid variant only for the matching stock pair.
    # External materials retain their original vertex and fragment code.
    if id == 1 && vs == @shader_dir+"/world.vs" && fs == @shader_dir+"/land.fs"
      solid = "// TUREAL_SOLID_CAMERA"
      if body.include?(solid)
        ccall("w_tu_camera_program",@handle,vertex,body.split(solid).join("#define TUREAL_SOLID_CAMERA 1"))
      marker = "// TUREAL_STATIC_CAPTURE"
      if vertex.include?(marker) && body.include?(marker)
        flag = "#define TUREAL_STATIC_CAPTURE 1"
        static_source = vertex.split(marker).join(flag)
        # These passes only write reflectance, normals and emission.
        # Lighting and reflection lookups belong to the camera pass.
        textured = body.split(marker).join(flag)
        plain = body.split(marker).join(flag+"\n#define TUREAL_VERTEX_COLOR 1")
        ccall("w_tu_surface_program",@handle,static_source,textured,false)
        ccall("w_tu_surface_program",@handle,static_source,plain,true)
    remove_deformation(id)
    @materials.push(id) if vs != nil && id > 0 && !@materials.include?(id)
    @irradiance.invalidate
    @reflection.invalidate

  -> deformed?(id)
    @deformations.has_key?(id)

  -> remove_deformation(id)
    invalidate_geometry() if @deformations.delete(id) != nil

  # A trusted GLSL function is injected before main in both vertex
  # programs. Each pass sees matching skinning, control values and time.
  -> deform(id,fn_path,fs,padding)
    raise "Expected a material slot from 3 to 121" if type(id) != "Int" || id < 3 || id > 121
    raise "Expected positive displacement bound" if !(padding > 0)
    hook = "#define TUREAL_DEFORM 1\n"+File.read(fn_path)+"\n"
    marker = "// TUREAL_DEFORMATION"
    color = vertex_source(@shader_dir+"/world.vs")
    velocity = vertex_source(@shader_dir+"/velocity.vs")
    raise "Missing deformation hook" if !color.include?(marker) || !velocity.include?(marker)
    v = color.split(marker).join(hook)
    m = velocity.split(marker).join(hook)
    shadow = fragment_text(@shader_dir+"/shadow.fs")
    flow = fragment_text(@shader_dir+"/velocity.fs")
    if !ccall("w_tu_deform",@handle,id,v,fragment_text(fs),shadow,m,flow,padding)
      raise "Cannot link deformation [fn_path] / [fs]"
    @materials.push(id) if !@materials.include?(id)
    @deformations[id] = [air_vertex(v)]
    invalidate_geometry()

  -> deform_controls(id,x,y = ~0.0,z = ~0.0,w = ~0.0)
    raise "No animated material in slot [id]" if !deformed?(id)
    raise "Invalid deformation controls" if !ccall("w_tu_controls",@handle,id,x,y,z,w)
    @deformations[id] = [@deformations[id][0],x,y,z,w]

  -> air_deformation(id,wind)
    return @deformations[id] if !wind || deformed?(id)
    @air_wind = [vertex_source(@shader_dir+"/world.vs")] if @air_wind == nil
    @air_wind

  -> air_vertex(source)
    source = vertex_source(@shader_dir+"/world.vs") if source == nil
    source.split("// TUREAL_STATIC_CAPTURE").join("#define TUREAL_AIR 1")

  -> fragment(id, path)
    shader(id,@shader_dir + "/world.vs",path)

  -> fragment_source(id, text)
    raise "Could not compile fragment" if !ccall("w_tu_fragment",@handle,id,vertex_source(@shader_dir + "/world.vs"),text)
    @local_shadows.invalidate if id == 0
    remove_deformation(id)
    @materials.push(id) if id > 0 && !@materials.include?(id)
    @irradiance.invalidate
    @reflection.invalidate

  -> release_shader(id)
    raise "Reserved shader slot" if id < 3
    ccall("w_tu_drop_shader",@handle,id)
    remove_deformation(id)
    @materials.delete(id)
    @irradiance.invalidate

  # The caller specifies the GLSL component type. A fragment replacement
  # may omit uniforms used by the original material.
  -> uniform(id,name,values,integer = false)
    n = values.size
    raise "Expected one to four components" if n < 1 || n > 4
    b = n >= 2 ? values[1] : 0
    c = n >= 3 ? values[2] : 0
    d = n >= 4 ? values[3] : 0
    ccall("w_tu_uniform",@handle,id,name,n,integer,values[0],b,c,d)

  # Material -1 denotes a standalone map set. glTF material zero occupies
  # slot 1 in raylib, after its default material.
  -> texture_info(id,channel = 0,material = -1)
    raw = ccall("w_tu_map_info",@handle,id,material,channel)
    raw == nil ? nil : TextureInfo.new(raw)

  -> preview_mip(id,level,model = false)
    ccall("w_tu_mip",@handle,id,model,level)
    # Don't let a later load inherit a pinned texture.
    @resident_maps.release(id) if model && level >= 0

  -> texture_maps(id,model = false)
    maps = []
    count = model ? ccall("w_tu_material_count",@handle,id) : 1
    count.times ->(m)
      6.times ->(j)
        info = texture_info(id,j,model ? m : -1)
        maps.push([j,info]) if info != nil
    maps

  # Reserve this shader slot and two consecutive texture slots for the
  # output and its four inputs. Run before any views that sample it.
  -> pattern(path,size = 512,id = 4,slot = 0)
    Pattern.new(self,@handle,path,size,id,slot)

  -> texture(id, path, channel = 0)
    raise "Invalid texture channel" if channel < 0 || channel > 5
    begin
      @upload.stage(path, 1 << channel, 0)
      ccall("w_tu_publish", @handle, id, false)
    ensure
      ccall("w_tu_discard", @handle)

  # Replace one channel with an in-memory row-major R8 or RGBA8 field.
  # The bridge copies the bytes to the GPU synchronously.
  # Choose mipmaps = false for point-sampled fields updated in place.
  -> pixels(id,width,height,buffer,channel = 0,mipmaps = true)
    raise "Invalid texture channel" if channel < 0 || channel > 5
    begin
      raise "Invalid texture data" if !ccall("w_tu_stage",@handle,channel,width,height,buffer,mipmaps)
      ccall("w_tu_publish",@handle,id,false)
    ensure
      ccall("w_tu_discard",@handle)

  -> update_pixels(id,x,y,width,height,buffer,channel = 0)
    raise "Invalid texture channel" if channel < 0 || channel > 5
    if !ccall("w_tu_update_pixels",@handle,id,channel,x,y,width,height,buffer)
      raise "Invalid single-level texture update"

  -> model(id, path)
    load_model(id,path)
    add(id, 1, true)

  -> load_model(id,path)
    gltf = [".glb",".gltf"].include?(File.extname(path).downcase) ? Gltf.new(path) : nil
    count = gltf == nil ? 0 : gltf.materials.size + 1
    rig = GltfSkin.read(gltf)
    key = @share_maps ? @resident_maps.signature(gltf,@upload.compressed) : nil
    donor = @resident_maps.find(key)
    begin
      if donor != nil
        begin
          @resident_maps.stage(@handle,gltf,count)
        rescue error
          # A temporary geometry file is optional on read-only hosts.
          ccall("w_tu_discard_model",@handle)
          donor = nil
      if donor == nil
        raise "Could not load [path]" if !ccall("w_tu_stage_model",@handle,path,count,rig == nil ? 0 : rig.joints.size)
      if gltf != nil
        shared = {}
        gltf.materials.each_with_index ->(item,i)
          f = item.factors
          c = item.color
          loaded = ccall("w_tu_factors",@handle,i+1,f[0],f[1],f[2],f[3],f[4],c[0],c[1],c[2],c[3],item.mode,item.cutoff,item.two_sided,item.normal_scale,item.occlusion)
          if donor == nil
            @upload.missing_maps(gltf,item,loaded,i+1,shared)
            ccall("w_tu_fill_maps",@handle,i+1)
        if donor != nil
          raise "Could not share model maps" if !ccall("w_tu_inherit_maps",@handle,donor)
      ccall("w_tu_commit_model",@handle,id)
      @resident_maps.publish(id,key,donor != nil)
      @rigs[id] = rig
      @nodes.each ->(n)
        n.forget_model(id) if rig != nil
        n.bind_rig(rig) if n.source?(id)
    ensure
      ccall("w_tu_discard_model",@handle)

  -> model_triangles(id)
    ccall("w_tu_model_triangles",@handle,id)

  -> release_model(id)
    @resident_maps.release(id)
    @rigs.delete(id)
    @nodes.each ->(n)
      n.forget_model(id)
      n.bind_rig(nil) if n.source?(id)
    ccall("w_tu_drop_model",@handle,id)

  -> release_surface(id)
    raise "Reserved surface slot" if id < 3
    ccall("w_tu_drop_surface",@handle,id)
    remove_deformation(id)
    @materials.delete(id)
    @irradiance.invalidate

  -> batch(slot, imported = false)
    while @groups[@free_group] != nil
      @free_group += 1
    instances(@free_group,slot,imported)

  -> instances(group, slot, imported = false)
    raise "Group already in use" if @groups[group] != nil
    node = Node.new(self,@handle,slot,1,imported,group)
    node.bind_rig(@rigs[slot]) if imported
    node.clear_instances
    @groups[group] = node
    @nodes.push(node)
    node

  -> remove_group(group)
    node = @groups.delete(group)
    if node != nil
      ccall("w_tu_retire",@handle,group)
      @free_group = group if group < @free_group
      @rays.remove(node)
      @nodes.delete(node)

  -> model_bounds(id)
    bounds = []
    6.times ->(i) bounds.push(ccall("w_tu_bound",@handle,id,i))
    bounds

  -> add(slot, shader = 1, imported = false)
    node = Node.new(self,@handle, slot, shader, imported)
    node.bind_rig(@rigs[slot]) if imported
    @nodes.push(node)
    node

  -> close
    return if @handle == 0
    ccall("w_tu_release",@handle)
    @handle = 0
    @nodes = []
    @groups = {}

  -> placements(level)
    ccall("w_tu_placements",@handle,level)

  # One byte per caller-supplied cell ID. Bits 1, 2 and 4 record
  # opaque or masked submissions to sun, mirror and camera respectively.
  -> trace_cells(count)
    raise "Invalid cell trace" if type(count) != "Int" || count < 0 || count > 1048576
    raise "Cannot allocate cell trace" if !ccall("w_tu_trace_cells",@handle,count)

  -> cell_trace
    ccall("w_tu_cell_trace",@handle)

  -> render(time, center_x, center_z, span)
    depth(center_x,center_z,span,false,true,time)
    view(time,@camera)

  -> film(shader_dir)
    Film.new(self,@handle,shader_dir)

  # Light indices follow the atlas, with fixed lights first. Draw in
  # display coordinates after the camera pass, including during pause.
  -> lamp_panorama(index,x,y,width,height)
    return false if @handle == 0 || @local_shadows.pixels == 0 || index < 0 || index >= @local_shadows.masks.size
    if @panorama_ready == nil
      path = @shader_dir+"/lamp_panorama.fs"
      @panorama_ready = File.file?(path) && ccall("w_tu_panorama_program",@handle,fragment_text(path))
    @panorama_ready && ccall("w_tu_lamp_panorama",@handle,index,x,y,width,height)

  -> terrain_pages(path,first_slot,budget,shader,span,height,texture = -1)
    TerrainPages.new(self,@mesh,path,first_slot,budget,shader,span,height,texture)

  -> mesh_pages(path,first_slot,budget,shader,texture = -1)
    MeshPages.new(self,@handle,path,first_slot,budget,shader,texture)

  # Bind the same phase to every eye and light transport pass. Keep the
  # zero cover after clearing a layer in case a cached program was idle.
  -> bind_clouds(id)
    return if @cloud_projection == nil
    uniform(id,"cloudProjection",@cloud_projection) if @clouds != nil
    uniform(id,"cloudCover",@cloud_cover)

  # Opt in with an integer revision covering all caster transforms,
  # geometry, visibility and alpha. Dynamic scenes leave it nil.
  rw :sun_revision, :partial_sun
  ro :sun_cached, :sun_pixels

  # Diagnostic readback for the last directional pass in this context.
  -> sun_snapshot
    ccall("w_tu_view_snapshot",@handle,-1)

  -> sun_depth(center_x,center_z,span,sx,sy,sz,enabled,time)
    key = nil
    if enabled && @sun_revision != nil && type(@sun_revision) == "Int" && @view_nodes == nil && @deformations.size == 0
      key = [@sun_revision,center_x,center_z,span,sx,sy,sz,@shadow_size,@sun_radius,@sun_boundary,@solid_sun,@instancing,@culling,@cell_culling]
    valid = key != nil && key == @sun_key && @sun_serial == ccall("w_tu_sun_serial")
    @sun_cached = valid && @sun_edits.size == 0
    @sun_pixels = 0
    if @sun_cached
      @casters = 0
      @shadow_calls = 0
      @solid_calls = 0
      @shared_corners = 0
      @shadow_reused = 0
      return
    @sun_key = nil
    distance = 55
    extent = span * ~0.5 / Math.sqrt(sx*sx + sy*sy + sz*sz)
    distance = extent + 1 if extent >= distance
    ccall("w_tu_camera", center_x + distance * sx, distance * sy, center_z + distance * sz, center_x, 0, center_z, span, false)
    dirty = valid && @partial_sun ? @sun_edits : nil
    @sun_pixels = ccall("w_tu_pass", @handle, true, @instancing, @cell_culling, 1, dirty)
    @sun_edits = []
    begin
      uniform(0,"time",[time])
      ccall("w_tu_sun_pass",@handle,@solid_sun,time,@sun_radius,@sun_boundary)
      @casters = 0
      visible = @view_nodes == nil ? @nodes : @view_nodes
      if enabled && @sun_pixels > 0
        visible.each ->(node) @casters += node.draw(true,@culling)
      @shared_corners = ccall("w_tu_shared_corners",@handle)
      @solid_calls = ccall("w_tu_solid_calls",@handle)
      @shadow_calls = ccall("w_tu_calls",@handle)
      @shadow_reused = ccall("w_tu_reused",@handle)
    ensure
      ccall("w_tu_finish", @handle, true)
    if key != nil
      @sun_key = key
      @sun_serial = ccall("w_tu_sun_serial")

  -> depth(center_x,center_z,span,perspective = false,enabled = true,time = ~0.0)
    raise "Scene is closed" if @handle == 0
    @rays.update
    raise "Up to 12 local lights" if @lights.size > 12
    @depth_timings.push(ccall("w_tu_fence_time")) if @depth_timings != nil
    track = enabled && (@lights.size > 0 || @light_grid.count > 0)
    poses = track && @local_shadows.track_poses
    @nodes.each ->(node)
      node.prepare(perspective)
      node.track_caster(@local_shadows) if poses && node.visible && node.moving_caster
    if @deformations.size > 0 || @reflect_animation
      ccall("w_tu_deform_time",@handle,time)
      reflect = false
      @nodes.each ->(node)
        if node.visible && deformed?(node.shader)
          node.track_caster(@local_shadows) if track && !(poses && node.moving_caster)
          reflect = true if node.probe_visible
      @reflection.invalidate if reflect || @reflect_animation
      @reflect_animation = reflect
    if @has_glass
      rgb = @nodes.any? ->(node) node.visible && node.transmission && node.optics != nil && node.casts
      invalidate_geometry() if ccall("w_tu_rgb_shadows",@handle,rgb)
    @local_shadows.render(self,enabled,time)
    @depth_timings.push(ccall("w_tu_fence_time")) if @depth_timings != nil
    started = ccall("w_tu_time")
    @lights.each_with_index ->(light,i) light.upload(@handle,i)
    raise "Could not allocate shadow map" if !ccall("w_tu_shadow_size",@handle,@shadow_size)
    sx = @sun[0]
    sy = @sun[1]
    sz = @sun[2]
    # Games with an explicit height bound can fit their shadow map to a
    # zoomed view instead of drawing the entire world at low texel density.
    if @receiver_height != nil && !perspective
      fit = @camera.shadow_span(@receiver_height)
      if fit < span
        span = fit
        center_x = @camera.x.round
        center_z = @camera.z.round
    sun_depth(center_x,center_z,span,sx,sy,sz,enabled,time)
    @shadow_ms = (ccall("w_tu_time")-started)*1000
    @depth_timings.push(ccall("w_tu_fence_time")) if @depth_timings != nil
    if @clouds != nil || @cloud_projection != nil
      @cloud_projection = @clouds.projection(time) if @clouds != nil
      @cloud_cover = @clouds == nil ? [0,0] : [@clouds.cover,@clouds.opacity]
      @materials.each ->(id) bind_clouds(id)
    @irradiance.render(self,@shader_dir,enabled)
    @reflection.render(self,time)
    if @beams.size > 0 && @channel_view == 0
      @beams.each_with_index ->(beam,i) project_caustics(beam,i,time)

  -> draw_backdrop
    ticket = ccall("w_tu_begin_backdrop",@late_backdrop,@measure_backdrop)
    begin
      @submitted += @backdrop.draw(false,@culling)
    ensure
      @backdrop_samples = ccall("w_tu_end_backdrop",@late_backdrop,ticket)

  -> view(time,lens,mirror = false,layer_air = false)
    split = ccall("w_tu_time")
    sx = @sun[0]
    sy = @sun[1]
    sz = @sun[2]
    lens.apply
    probe = lens == @reflection
    ccall("w_tu_pass", @handle, false, @instancing, @cell_culling, probe ? 0 : (mirror ? 2 : 4),nil)
    begin
      ccall("w_tu_camera_coverage",@handle,@solid_camera && !mirror && !probe)
      @materials.each ->(id) ccall("w_tu_bind", @handle, id, time, sx, sy, sz, @sea_level, @channel_view,@night,@lights.size)
      @submitted = 0
      visible = probe || @view_nodes == nil ? @nodes : @view_nodes
      first = nil
      if !mirror && !probe
        @backdrop_samples = -1
        if @backdrop != nil && @backdrop.primary_visible && visible.size > 0 && visible[0] == @backdrop
          first = @backdrop
          draw_backdrop() if !@late_backdrop
      visible.each ->(node)
        next if !mirror && !probe && !node.primary_visible
        next if @receiver_only && !mirror && !probe && node.optics != nil && @beams.any?(->(beam) beam.nodes.include?(node))
        if node != first && (!mirror || node.reflects) && (!probe || (node.probe_visible && !(@offscreen_refraction && node.optics != nil)))
          @submitted += node.draw(false,@culling)
      draw_backdrop() if first != nil && @late_backdrop
      @transparent = ccall("w_tu_transparent",@handle,layer_air,@glass_layers,@crop_glass,!mirror && !probe && @channel_view == 0,@ordered,@weighted,@offscreen_refraction)
      @solid_draws = ccall("w_tu_solid_draws",@handle)
      @solid_triangles = ccall("w_tu_solid_triangles",@handle)
      @calls = ccall("w_tu_calls",@handle)
      @reused = ccall("w_tu_reused",@handle)
    ensure
      ccall("w_tu_finish", @handle, false)
    @color_ms = (ccall("w_tu_time")-split)*1000

  -> finish_layers(reach)
    return if @transparent == 0
    raise "Cannot composite transparent air layers" if !ccall("w_tu_finish_layers",@handle,reach)
    @calls = ccall("w_tu_calls",@handle)

  # Stage the whole replacement. A failed reload leaves the live set intact.
  -> material(id, folder)
    raise "Missing material folder [folder]" if !File.directory?(folder)
    maps = MaterialSet.new(File.children(folder))
    begin
      maps.sources.each ->(name)
        path = folder + "/" + name
        @upload.stage(path, maps.mask(name), maps.mode(name))
      ccall("w_tu_publish", @handle, id, true)
    ensure
      ccall("w_tu_discard", @handle)
    id
