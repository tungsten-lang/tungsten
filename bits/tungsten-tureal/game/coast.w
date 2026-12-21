use ../lib/tureal
use voyage
use charts
use shore
use lighthouse
use harbor
use market
use wilds
use rescue_coast
use lighting
use crew
use graphics_settings
use approach
use overview
use tide_cache
in Tidelight

# Terrain and props have different materials but share one invalidation unit.
+ Sector
  ro :ground, :props, :triangles, :extra, :slot
  rw :radius

  -> new(scene, @id, texture,@tides)
    @scene = scene
    # Slots below 256 are reserved for individual characters and scenery.
    # Four live uploads followed by two inactive ground versions.
    @slot = 256 + 6*@id
    @ground = scene.add(@slot)
    @ground.texture = texture
    @ground.tiling = ~0.275
    @ground.strength = ~0.28
    @props = scene.add(@slot+1)
    @props.vertex_tags = true
    @triangles = 0
    @extra = 0
    @radius = ~0.0
    @counts = [0,0,0,0]
    @boxes = [[],[],[],[]]

  # Bounds include an entry for every cell. GPU ranges only exist for
  # nonempty cells, so count the old ranges even when a cell disappears.
  -> segments(mesh,slot,cells,changed,patch,&)
    old = @boxes[slot]
    boxes = []
    matching = old.size == cells.size
    index = 0
    j = 0
    while j < cells.size
      i = cells[j]
      if patch && matching && changed[i] == 0
        mesh.retain_segment(@slot+slot,index) if old[j] != nil
        boxes.push(old[j])
      else
        box = yield i
        boxes.push(box)
        if matching && changed[i] == 1
          @scene.invalidate_bounds(old[j])
          @scene.invalidate_bounds(box) if old[j] != box
      index += 1 if matching && old[j] != nil
      j += 1
    @boxes[slot] = boxes

  # Switching the displayed level can affect the entire sector.
  -> invalidate_visible(full)
    @scene.invalidate_bounds(@ground.bounds,@id,full) if @ground.visible
    @scene.invalidate_bounds(@props.bounds,@id,full) if @props.visible

  # Both footprints are needed if the actual cut chooses a different
  # level. Record the mismatch until the predicted switch takes place.
  -> predict(record,current)
    record.expires(@ground.bounds,@id,current) if @ground.visible
    record.expires(@props.bounds,@id,current) if @props.visible

  # A pure tide change affects sandbars only. Restore per-cell bounds
  # along with the upload so later patches use the correct range numbers.
  -> tide(mesh,offset,cells,changed,allowed)
    live = @slot+offset
    if !allowed || @counts[offset] == 0 || @boxes[offset].size != cells.size
      @tides.discard(live)
      return nil
    prior = @tides.lookup(live)
    if prior == nil
      bytes = @counts[offset]*108+mesh.sun_index_bytes(live)
      return nil if bytes > @tides.reserve.limit
      return [@slot+4+offset / 2,@counts[offset],@boxes[offset]]
    old = @boxes[offset]
    @tides.activate(live,prior[0],@counts[offset],old)
    @counts[offset] = prior[1]
    @boxes[offset] = prior[2]
    cells.each_with_index ->(i,j)
      if changed[i] == 1
        @scene.invalidate_bounds(old[j])
        @scene.invalidate_bounds(prior[2][j]) if old[j] != prior[2][j]
    finish(offset == 2)
    true

  -> upload_ground(mesh,full,far = false,cache = false,save = nil)
    offset = full ? 2 : 0
    limit = cache ? 4194304 : (far ? 65536 : 0)
    if save == nil
      @counts[offset] = mesh.upload(@slot+offset,false,limit,true)
    else
      @counts[offset] = mesh.branch(@slot+offset,save[0],limit)
      @tides.activate(@slot+offset,save[0],save[1],save[2])

  -> upload_props(mesh,full,cache = false)
    offset = full ? 2 : 0
    @counts[offset+1] = mesh.upload(@slot+offset+1,false,cache ? 4194304 : 0,true)
    finish(full)

  -> finish(full)
    @triangles = @counts[0]+@counts[1]
    @extra = @counts[2]+@counts[3]
    show(full)

  -> detail_bytes
    @extra*108+@scene.mesh.sun_index_bytes(@slot+2)+@scene.mesh.sun_index_bytes(@slot+3)

  -> show(full)
    offset = full ? 2 : 0
    @ground.mesh_slot(@slot+offset)
    @props.mesh_slot(@slot+offset+1)
    @ground.visible = @counts[offset] > 0
    @props.visible = @counts[offset+1] > 0

  -> evict(mesh)
    @tides.discard(@slot+2)
    if @extra > 0
      mesh.upload(@slot+2)
      mesh.upload(@slot+3)
      @extra = 0
      @counts[2] = 0
      @counts[3] = 0
    @boxes[2] = []
    @boxes[3] = []
    show(false)

+ Coast
  ro :edit_cells, :shore_bytes
  ro :scene, :courier, :surfaces, :triangles, :rebuilt, :uploaded, :copied, :material
  rw :lamp_boundary
  ro :high, :companion, :lighting, :keeper, :sailor
  ro :stream, :streamed, :stream_triangles, :sectors, :stream_ms
  rw :stream_budget, :patches, :cache_edits
  ro :approach, :prepared, :overview, :tides
  ro :graphics, :film, :film_error

  -> new(@scene, assets, storage = nil)
    @reserve_limit = 32*1024*1024
    @graphics = GraphicsSettings.new(storage)
    @shader_dir = assets + "/shaders"
    @film = nil
    @film_error = ""
    @scene.shadow_quality(@graphics.shadow)
    @lamp_boundary = 0
    @scene.local_shadows.cached = true
    @scene.local_shadows.indexed = true
    @scene.local_shadows.range_culling = true
    @scene.local_shadows.track_poses = true
    @scene.local_shadows.auto_layers = true
    @scene.cell_culling = true
    @scene.solid_sun = true
    @scene.irradiance.cached = true
    @scene.irradiance.reserve_regions(3)
    @surfaces = [~0.24, ~0.51, ~0.78, ~1.05]
    @scene.receiver_height = ~4.0
    @scene.sea_level = ~0.0
    @lighting = Lighting.new(@scene,assets)
    @m = @scene.mesh
    @m.reserve_mirrors(64*1024*1024)
    @tides = TideCache.new(@m)
    @cache_edits = true
    @overview = Overview.new(@scene)
    @custom_ground = false
    @patches = true
    @high = false
    @rescue = RescueCoast.new(@m)
    @port = Harbor.new(@m)
    @wilds = Wilds.new(@m)
    @companion = nil
    @m.block(0, -1, 0, 500, 1, 500, 0xffffffff)
    @m.upload(0)
    ocean = @scene.add(0, 2)
    @ocean = ocean
    @scene.backdrop = ocean
    @scene.late_backdrop = true
    @water = nil
    @divider = 0
    @polish_split = false
    ocean.casts = false
    ocean.reflects = false
    ocean.texture = 2
    @shore_lookup = true
    @cache = nil
    @stream = nil
    @streamed = 0
    @stream_ms = ~0.0
    @stream_triangles = 0
    @approach = nil
    @prepared = 0
    @stream_budget = 2
    @sectors = []
    @material = Env.get("TUREAL_MATERIAL") || assets + "/materials/rocky_terrain_02"
    reload_material()
    @boat = @scene.model(0, assets + "/models/cutter.obj")
    @boat.local_caster = false
    @boat.scale = ~0.85
    @keeper = Mariner.new(@scene,3,false)
    @courier = @keeper.node
    @birds = []
    @m.tri([-~0.29,~0.12,0], [0,0,~0.09], [0,0,-~0.06], 0xfff5d8ff)
    @m.tri([~0.29,~0.12,0], [0,0,-~0.06], [0,0,~0.09], 0xfff5d8ff)
    @m.upload(4)
    5.times -> @birds.push(@scene.add(4))
    @birds.each ->(bird) bird.local_caster = false

  -> reload_material
    apply_material(@material)

  -> apply_material(folder)
    @texture = @scene.material(1,folder)
    @scene.invalidate_geometry
    @material = folder

  -> bind_ground(surfaces,style)
    @custom_ground = style != nil
    @sectors.each ->(sector) surfaces.bind(sector.ground,style,true)

  -> focus(grid, panel)
    @cx = (grid.width - 1) * ~0.5
    @cz = (grid.depth - 1) * ~0.5
    c = @scene.camera
    span = (grid.width + grid.depth) * ~0.52
    span = ~6.0 if span < 6
    wide = (grid.width + grid.depth) * ~0.74 * c.height / (c.width - panel)
    span = wide if wide > span
    c.reset(@cx, @cz, span)
    # Fit the tops of lighthouses as well as the ground. Keep the initial
    # view out of the HUD even on a short display.
    if panel == 0
      top = c.height
      bottom = 0
      i = 0
      while i < grid.count
        k = grid.tiles[i]
        if k != "."
          x = i % grid.width
          z = i / grid.width
          high = k == "B" ? ~2.85 : ~1.6
          a = c.project_y(x,altitude(grid,i) + high,z)
          b = c.project_y(x,-~0.7,z)
          top = a if a < top
          bottom = b if b > bottom
        i += 1
      factor = (bottom - top) / (c.height - 244)
      c.pan(0, (top + bottom - c.height) * ~0.5)
      c.zoom(factor) if factor > 1
    else
      c.pan(-panel * ~0.5,0)

  -> altitude(grid, i)
    k = grid.tiles[i]
    return ~0.12 if k == "s"
    return ~0.0 if ".~".include?(k)
    return ~0.12 if k == "="
    @surfaces[grid.heights[i]]

  -> pick(grid, mx, my, scenery = nil)
    ray = @scene.camera.sightline(mx,my)
    hit = ray.terrain(grid,@surfaces.last) ->(i) altitude(grid,i)
    scenery == nil ? hit : scenery.pick(ray,hit)

  # The scalar path is also the reference for GPU parity checks.
  -> shore_lookup(enabled)
    return if enabled == @shore_lookup
    @shore_lookup = enabled
    upload_shore() if @cache != nil

  -> upload_shore(rect = nil)
    w = @grid.width
    h = @grid.depth
    if @shore_lookup && rect != nil
      width = rect[2]-rect[0]
      height = rect[3]-rect[1]
      # Isolated tidal flats can span the entire map. Bound the number
      # of upload calls and keep a single rectangle for compact stamps.
      cells = @cache.water_cells
      if cells.size <= 16 && width*height > 50*cells.size
        cells.each ->(i) shore_region(w,h,i%w,i / w,5,5)
      else
        shore_region(w,h,rect[0],rect[1],width,height)
      return
    if @shore_lookup
      @scene.pixels(2,w+4,h+4,Shore.pack(@cache.shoreline,w,h),0,false)
      @shore_bytes = (w+4)*(h+4)*4
    else
      @scene.pixels(2,w,h,@cache.shoreline)
      @shore_bytes = w*h
    @scene.uniform(2,"packedShore",[@shore_lookup ? 1 : 0],true)

  -> shore_region(w,h,x,z,width,height)
    pixels = Shore.region(@cache.shoreline,w,h,x,z,width,height)
    @scene.update_pixels(2,x,z,width,height,pixels)
    @shore_bytes += pixels.size

  # The sea is a material change. It leaves the shore map, terrain,
  # shadow atlas and bounce field intact.
  -> water(state,divider = 0,polish_split = false)
    return if state == @water && @divider == divider && @polish_split == polish_split
    @film.reset_history if @film != nil
    @divider = divider
    @water = state
    @polish_split = polish_split
    @scene.uniform(2,"seaOptics",[state == nil ? 0 : state.finish,polish_split ? ~0.5 : 0])
    if state == nil
      @scene.uniform(2,"seaLook",[0,0,0])
    else
      @scene.uniform(2,"seaWind",state.wind)
      @scene.uniform(2,"seaLook",[state.foam / ~3.0,state.tint+1,divider])

  -> sky(state)
    return if state == @weather
    @film.reset_history if @film != nil
    @weather = state
    @scene.clouds = state == nil ? nil : state.layer

  -> build(grid, voyage, editing, preview_high = false, preview_light = 0, level = nil, cells = nil)
    stop_approach()
    water(level == nil ? nil : level.sea)
    sky(level == nil ? nil : level.weather)
    @grid = grid
    @voyage = voyage
    @editing = editing
    @high = editing ? preview_high : voyage.high?
    resized = @cache == nil || !@cache.chunks.matches(grid)
    @cache = ChartCache.new(grid) if resized
    phase = editing ? preview_light : 0
    @cache.sync(grid,voyage,editing,@high,phase > 0,cells)
    @tides.reset
    @edit_cells = @cache.edit_cells
    @lighting.build(self,grid,voyage,editing,phase) if @cache.lights_changed || @lighting.preview != phase
    @lighting.layer.sync(self,level,voyage,editing,preview_light)
    @courier.visible = !editing
    if !editing && (voyage.escort || voyage.convoy.include?(true)) && @companion == nil
      @sailor = Mariner.new(@scene,146,true)
      @companion = @sailor.node
    @companion.visible = !editing && voyage.escort if @companion != nil
    @radius = (grid.width + grid.depth) * ~0.285
    @span = grid.width + grid.depth + 4
    @cx = (grid.width - 1) * ~0.5
    @cz = (grid.depth - 1) * ~0.5
    if resized
      @tides.clear
      @overview.invalidate
      @scene.invalidate_geometry
      @sectors.each ->(sector) sector.evict(@m)
      @stream_triangles = 0
      count = @cache.chunks.parts.size
      @stream = @cache.streaming ? Tureal:DetailStream.new(@cache.chunks.parts,@reserve_limit) : nil
      while @sectors.size > count
        old = @sectors.pop
        # Empty uploads release the buffers of retired map sections.
        old.upload_ground(@m,false)
        old.upload_props(@m,false)
        @scene.nodes.delete(old.ground)
        @scene.nodes.delete(old.props)
      while @sectors.size < count
        @sectors.push(Sector.new(@scene,@sectors.size,@texture,@tides))
    @shore_bytes = 0
    upload_shore(@cache.water_bounds) if @cache.water_changed
    @triangles = 0
    @uploaded = 0
    @rebuilt = 0
    revised = []
    before = @m.copied_triangles
    @cache.chunks.parts.each ->(part)
      sector = @sectors[part.id]
      if part.dirty
        # Includes neighbor dependencies on shorelines and chunk seams.
        sector.evict(@m) if @stream != nil && @stream.reserve.take(part.id)
        @uploaded += bake(grid,voyage,editing,part.cells,sector,false,@patches)
        if @stream != nil && @stream.resident[part.id]
          @stream_triangles -= sector.extra
          @uploaded += bake(grid,voyage,editing,part.cells,sector,true,@patches)
          @stream_triangles += sector.extra
        part.dirty = false
        @rebuilt += 1
        revised.push(sector.slot)
      @triangles += sector.triangles
      @radius = sector.radius if sector.radius > @radius
    # A dormant variant may have been evicted without a visible patch.
    # Never resurrect its old lighting after a terrain edit.
    @scene.irradiance.history.clear if @stream != nil && @rebuilt > 0
    if @rebuilt > 0
      if @edit_cells != nil && @stream != nil
        @overview.revise(revised)
      else
        @overview.invalidate
    @copied = @m.copied_triangles-before

  # Limit dormant vertex and shadow index buffers. The overview
  # and every active chunk remain available even at zero reserve.
  -> reserve_detail(bytes)
    raise "Invalid mesh reserve" if type(bytes) != "Int" || bytes < 0
    stop_approach()
    @reserve_limit = bytes
    if @stream != nil
      @stream.reserve.resize(bytes).each ->(id) @sectors[id].evict(@m)

  -> padding
    # Allow for vertical extent and shadows cast into view. The lowest
    # in-game sun rises 0.4 units for ~0.76 units along the ground.
    sun = @scene.sun
    ~5.0 + ~4.0*Math.hypot(sun[0],sun[2]) / [sun[1].abs,~0.01].max

  -> update_detail(budget)
    @streamed = 0
    @prepared = 0
    return if @stream == nil
    retired = @stream.plan(@scene.camera,@scene.lod_enabled,padding())
    stop_approach() if @approach != nil && (retired.size > 0 || @stream.restored.size > 0 || @stream.pending.size > 0)
    retired.each ->(id)
      sector = @sectors[id]
      @stream_triangles -= sector.extra
      sector.invalidate_visible(false)
      sector.show(false)
      sector.invalidate_visible(false)
      @stream.reserve.keep(id,sector.detail_bytes).each ->(old) @sectors[old].evict(@m)
    @stream.restored.each ->(id)
      sector = @sectors[id]
      sector.invalidate_visible(true)
      sector.show(true)
      sector.invalidate_visible(true)
      @stream_triangles += sector.extra
    while @streamed+@prepared < budget && @stream.pending.size > 0
      part = @stream.next_chunk
      sector = @sectors[part.id]
      sector.invalidate_visible(true)
      if @stream.reserve.take(part.id)
        sector.show(true)
        @prepared += 1
      else
        bake(@grid,@voyage,@editing,part.cells,sector,true)
        @streamed += 1
      sector.invalidate_visible(true)
      @stream_triangles += sector.extra

  -> stop_approach
    @scene.irradiance.history.cancel if @approach != nil
    @approach = nil

  -> stage_chunk(id)
    sector = @sectors[id]
    reserve = @stream.reserve
    return true if reserve.includes?(id)
    return false if reserve.limit == 0 || @stream.resident[id]
    bake(@grid,@voyage,@editing,@stream.parts[id].cells,sector,true)
    sector.show(false)
    return true if reserve.stage(id,sector.detail_bytes)
    sector.evict(@m)
    false

  -> look_ahead(camera)
    field = @scene.irradiance
    if @stream == nil || !field.using_paths || field.history.limit == 0 || !field.cached || @stream.pending.size > 0
      stop_approach()
      return nil
    center = light_center(camera)
    origin = field.corner_for(center[0],~1.75,center[1],field.pitch)
    if (origin[0]-field.origin[0]).abs < 12 && (origin[2]-field.origin[2]).abs < 12
      stop_approach()
      return nil
    key = [origin,camera.x,camera.z,camera.span,camera.pitch,camera.yaw,camera.width,camera.height,@scene.lod_enabled,@stream_budget,field.extended]
    if @approach == nil || !@approach.matches(key)
      stop_approach()
      @approach = Approach.new(self,camera,key,origin)
    @approach.step
    @approach

  -> settle
    update_detail(@sectors.size)

  -> bake(grid,voyage,editing,cells,sector,full,patch = false)
    far = @stream != nil && !full
    offset = full ? 2 : 0
    changed = @cache.chunks.changed
    patch = false if @m.recorder != nil
    save = sector.tide(@m,offset,cells,changed,patch && @cache.tide_only)
    return 0 if save == true
    sector.radius = ~0.0
    cells.each ->(i)
      if !".~s=".include?(grid.tiles[i])
        distance = Math.hypot(i % grid.width - @cx,i / grid.width - @cz) + ~1.7
        sector.radius = distance if distance > sector.radius
    sector.segments(@m,offset,cells,changed,patch) ->(i)
      k = grid.tiles[i]
      x = i % grid.width
      z = i / grid.width
      y = altitude(grid, i)
      known = editing || voyage.seen[i]
      if !".~s=".include?(k)
        shore(grid, i, x, y, z, known,far)
      elsif k == "~"
        @m.block(x,0,z,~0.98,~0.02,~0.98,known ? 0x79d9c2ff : 0x61909cff)
        (far ? 2 : 4).times ->(j)
          @m.taper(x + j * ~0.21 - ~0.34,0,z + Math.sin(j * 4) * ~0.23,~0.11,~0.07,~0.06,5,0xffe6b0ff)
      elsif k == "="
        bridge(x,z)
      elsif k == "s"
        @rescue.sandbar(x,z,i,known,@high)
      @m.segment_bounds(false,i)
    sent = @m.pending_triangles
    cache = @cache_edits
    sector.upload_ground(@m,full,far,cache,save)
    if save != nil
      sector.finish(full)
      return sent
    sector.segments(@m,offset+1,cells,changed,patch) ->(i)
      k = grid.tiles[i]
      x = i % grid.width
      z = i / grid.width
      y = altitude(grid, i)
      known = editing || voyage.seen[i]
      used = !editing && voyage.used[i]
      if k == "f"
        forest(x,y,z,known,used,i,far)
      elsif k == "^"
        if far
          peak(x,y,z,known)
        else
          @wilds.crag(x-~0.074,y,z-~0.062,~0.572,~1.23,i,known)
          @wilds.crag(x+~0.28,y,z+~0.242,~0.354,~0.72,i+2,known)
      elsif k == "B"
        Lighthouse.draw(@m,x,y,z,used || @lighting.preview > 0,!far)
      elsif k == "P" && known
        ruin(x,y,z,used)
      elsif k == "M" && known
        Market.draw(@m,x,y,z,used,far)
      elsif k == "R" && known
        @rescue.camp(x,y,z,used)
      elsif k == "H"
        @port.draw(x,y,z)
      elsif k == "g" && known
        @wilds.meadow(x,y,z,i) if !far
      @m.segment_bounds(sector.props.vertex_tags,i)
    sent += @m.pending_triangles
    sector.upload_props(@m,full,cache)
    sent

  -> shore(grid, i, x, y, z, known,far)
    sand = known ? 0xe8bd79ff : 0x788997ff
    cliff = known ? 0x957867ff : 0x465870ff
    grass = [0x9dba60ff,0xacbf67ff,0xbac570ff,0x90b361ff,0x94b664ff]
    color = known ? grass[(i * 31 + z * 7) % 5] : 0x63857bff
    if far
      @m.quad([x-~0.5,y,z-~0.5],[x-~0.5,y,z+~0.5],[x+~0.5,y,z+~0.5],[x+~0.5,y,z-~0.5],color)
    else
      @m.block(x,0,z,~1.0, y - ~0.07,~1.0,cliff)
      @m.block(x,y - ~0.07,z,~1.0,~0.07,~1.0,color)
    [[1,0],[-1,0],[0,1],[0,-1]].each ->(dir)
      dx = dir[0]
      dz = dir[1]
      other = grid.index(x + dx, z + dz)
      if far
        low = other < 0 || ".~s=".include?(grid.tiles[other]) ? ~0.0 : altitude(grid,other)
        if low < y
          a = x + dx * ~0.5
          b = z + dz * ~0.5
          u = dz * ~0.5
          v = -dx * ~0.5
          @m.quad([a-u,low,b-v],[a+u,low,b+v],[a+u,y,b+v],[a-u,y,b-v],cliff)
      if other < 0 || ".~s".include?(grid.tiles[other])
        if far
          a = x + dx * ~0.48
          b = z + dz * ~0.48
          w = dx == 0 ? ~1.0 : ~0.26
          d = dz == 0 ? ~1.0 : ~0.26
          @m.block(a,0,b,w,~0.115,d,sand)
        else
          @wilds.bank(x,z,dx,dz,i,known)
          adjacent = grid.index(x+dz,z-dx)
          if adjacent < 0 || ".~s".include?(grid.tiles[adjacent])
            @wilds.corner(x+(dx+dz)*~0.5,z+(dz-dx)*~0.5,dx,dz,known)

  -> forest(x,y,z,known,used,seed,far)
    4.times ->(j)
      a = x + Math.cos(j * ~1.62 + seed) * ~0.28
      b = z + Math.sin(j * ~1.62 + seed) * ~0.28
      h = ~0.69 + ~0.16 * ((seed + j) % 4)
      if !far || (used && j > 0)
        @m.taper(a,y,b,~0.055,~0.042,~0.27,far ? 3 : 6,0x714b33ff)
      if far && (!used || j == 0)
        @m.taper(a,y,b,h*~0.3,0,h*~1.08,5,known ? 0x24715aff : 0x325f64ff)
      elsif !used || j == 0
        @wilds.spruce(a,y,b,h,seed+j,known)

  -> peak(x,y,z,known)
    stone = known ? 0x737788ff : 0x496379ff
    @m.taper(x,y,z,~0.64,~0.21,~0.83,7,stone)
    @m.taper(x,y + ~0.83,z,~0.22,0,~0.41,7,0xdfe7dcff)
    @m.taper(x + ~0.28,y,z + ~0.24,~0.39,~0.13,~0.55,5,0x536377ff)
    @m.taper(x + ~0.28,y + ~0.55,z + ~0.24,~0.13,0,~0.21,5,0xbccbd4ff)

  -> ruin(x,y,z,used)
    @m.taper(x,y,z,~0.44,~0.37,~0.16,6,0x77848cff)
    3.times ->(j)
      a = j * ~2.094
      @m.block(x + Math.cos(a) * ~0.34,y,z + Math.sin(a) * ~0.34,~0.13,~0.35 + ~0.12 * j,~0.13,0xc9c6afff)
    if !used
      @m.taper(x,y + ~0.34,z,0,~0.2,~0.32,5,0x109badff)
      @m.taper(x,y + ~0.66,z,~0.2,0,~0.29,5,0x65fff4fd)

  -> bridge(x,z)
    6.times ->(j)
      @m.block(x,~0.06,z - ~0.41 + ~0.165 * j,~0.92,~0.06,~0.14,0xc28a4eff)
    [-~0.42,~0.42].each ->(dx)
      [-~0.42,~0.42].each ->(dz)
        @m.taper(x + dx,0,z + dz,~0.055,~0.05,~0.29,6,0x885434ff)

  -> reveal_subject(name,node)
    if node == nil || !node.visible
      @scene.uniform(1,name,[0,0,0,0])
    else
      @scene.uniform(1,name,[node.x,node.y,node.z,node.scale])

  # Center small islands on one stable grid. On larger charts move by
  # whole groups of probes so overlapping samples stay at the same points.
  -> light_center(camera)
    x = @grid.width <= 24 ? @cx : (camera.x / ~4.0).round*4
    z = @grid.depth <= 24 ? @cz : (camera.z / ~4.0).round*4
    [x,z]

  -> bounce
    field = @scene.irradiance
    if !@graphics.enhanced || !@graphics.indirect
      field.gain(~0.0)
      return
    step = ~0.25
    center = light_center(@scene.camera)
    field.region(center[0],~1.75,center[1],step,@grid.width > 24 || @grid.depth > 24)
    field.iterations(@graphics.bounces)
    field.extended = @graphics.skylight
    dusk = [[(~0.8-@scene.sun[1])*2,~0.0].max,~1.0].min
    daylight = ~1.0-@scene.night
    if field.extended
      sky = ~0.05+~0.25*daylight
      field.sky([~0.45*sky,~0.73*sky,sky],[sky,~0.7*sky,~0.48*sky])
    field.sunlight = [(~1.38+~0.22*dusk)*daylight,(~1.09-~0.46*dusk)*daylight,(~0.72-~0.46*dusk)*daylight]
    field.gain(~0.85)

  -> draw(time,grid = 1,compare_lamps = false)
    started = ccall("w_tu_time")
    @scene.local_shadows.resolution(@graphics.local)
    update_detail(@stream_budget)
    @stream_ms = (ccall("w_tu_time")-started)*1000
    if @scene.camera.span > 80 || @scene.camera.x.abs > 140 || @scene.camera.z.abs > 140
      @ocean.place(@scene.camera.x,0,@scene.camera.z)
    else
      @ocean.place(0,0,0)
    @ocean.scale = [~1.0,@scene.camera.span / ~128.0].max
    reveal_subject("subjectA",@courier)
    reveal_subject("subjectB",@companion)
    lamp = @keeper.lantern
    @scene.uniform(1,"lanternGlass",[lamp[0],lamp[1],lamp[2],@scene.night])
    @lighting.update(time,@courier.visible ? lamp : nil)
    a = time * ~0.047 + ~1.46
    @boat.place(@cx + @radius * Math.cos(a),~0.108 + ~0.018 * Math.sin(time*2),@cz + @radius * Math.sin(a))
    @boat.yaw = -a
    @scene.uniform(2,"vessel",[@boat.x,@boat.z,-Math.sin(a),Math.cos(a)])
    j = 0
    while j < @birds.size
      bird = @birds[j]
      a = time * ~0.21 + j * ~0.18
      bird.place(@cx + Math.cos(a) * (5 + j % 2), ~3.4 + ~0.16 * Math.sin(a * 9), @cz + Math.sin(a) * (5 + j % 2))
      bird.yaw = -a
      j += 1
    if @graphics.enhanced
      begin
        @film = @scene.film(@shader_dir) if @film == nil
        @film.supersample(grid)
        @film.antialias(@graphics.temporal)
        @film.render_scale(@graphics.percent)
        @film.mirror_scale(@graphics.mirror_divisor)
        @film.resize(ccall("w_tu_width"),ccall("w_tu_height"))
        @scene.irradiance.prepare(@scene,@shader_dir) if @graphics.indirect
        @film_error = ""
      rescue error
        @graphics.change(0)
        @film_error = "Enhanced rendering unavailable"
        << error
    compare = compare_lamps && @graphics.enhanced && @graphics.local > 0
    soft = @graphics.enhanced && @graphics.local > 0 && (@graphics.soft_lamps || compare)
    @film.reset_history if @film != nil && @comparing_lamps != compare
    @comparing_lamps = compare
    @scene.local_shadows.filter(soft ? ~0.10 : 0,compare ? @film.raster_width / 2 : @lamp_boundary)
    bounce()
    @scene.view_nodes = @overview.select(@stream,@sectors,@custom_ground)
    begin
      render(time)
    ensure
      @scene.view_nodes = nil

  -> render(time)
    @scene.sun_radius = @graphics.enhanced && @graphics.soft_sun ? ~0.065 : ~0.0
    if @graphics.enhanced
      @film.reflections = @graphics.reflections
      @film.bloom = @graphics.bloom
      @film.contact = @graphics.contact ? ~1.67 : ~0.0
      @film.shafts = false
      @scene.uniform(2,"mirrorSize",@film.reflections ? [@film.raster_width,@film.raster_height] : [0,0])
      @film.render(time,@scene.camera,@cx,@cz,@span)
    else
      @film.reset_history if @film != nil
      @scene.uniform(2,"mirrorSize",[0,0])
      @scene.render(time,@cx,@cz,@span)
