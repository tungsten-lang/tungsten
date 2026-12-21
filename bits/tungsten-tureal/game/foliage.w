use ../lib/scatter
use ../lib/pages
in Tidelight

# The alpha tag 251 selects the same breeze in the color, sun and
# velocity shaders. Fold the blades so both faces catch the light.
+ Nursery
  -> new(@mesh)

  -> blade(angle,base,height,span,width,color)
    u = Math.cos(angle)
    v = Math.sin(angle)
    foot = [0,base,0]
    fold = [u*span*~0.38,base+height*~0.64,v*span*~0.38]
    left = [fold[0]-v*width,fold[1]-~0.014,fold[2]+u*width]
    right = [fold[0]+v*width,fold[1]-~0.014,fold[2]-u*width]
    tip = [u*span,base+height,v*span]
    @mesh.quad(foot,left,tip,fold,color)
    @mesh.quad(foot,fold,tip,right,0x649438fb)

  -> leaves
    4.times ->(j)
      blade(j*~2.4,~0.0,~0.102+j*~0.016,~0.119-j*~0.008,~0.027,0x8ebd42fb)

  -> poppy
    @mesh.taper(0,0,0,~0.008,~0.005,~0.201,3,0x416f32fb)
    6.times ->(i)
      a = i*~1.047197551
      u = Math.cos(a)
      v = Math.sin(a)
      h = i%2 == 0 ? ~0.247 : ~0.236
      x = u*~0.061
      z = v*~0.061
      color = i%2 == 0 ? 0xff532afb : 0xe93426fb
      @mesh.quad([0,~0.198,0],[x-v*~0.041,h,z+u*~0.041],[u*~0.086,h+~0.005,v*~0.086],[x+v*~0.041,h,z-u*~0.041],color)
    @mesh.taper(0,~0.204,0,~0.024,~0.025,~0.013,6,0x462335fb)
    @mesh.taper(0,~0.217,0,~0.016,~0.013,~0.008,6,0xffcf54fb)

  -> lupine
    @mesh.taper(0,0,0,~0.009,~0.006,~0.35,3,0x547235fb)
    colors = [0x4836b9fb,0x6a42e1fb,0x8358e8fb,0x997afffb,0xc2aefffb,0xffecfffb]
    colors.each_with_index ->(color,j)
      h = ~0.16+j*~0.037
      radius = ~0.057-~0.005*j
      5.times ->(k)
        a = k*~1.256637+j*~0.63
        dx = Math.cos(a)
        dz = Math.sin(a)
        x = radius*dx
        z = radius*dz
        y = h+~0.04
        @mesh.quad([0,h,0],[x*~0.61-dz*radius*~0.57,y,z*~0.61+dx*radius*~0.57],[x,y+~0.015,z],[x*~0.61+dz*radius*~0.57,y,z*~0.61-dx*radius*~0.57],color)

  -> oats
    5.times ->(i)
      blade(i*~2.4,0,~0.184+~0.024*i,~0.128,~0.014,0xe1bd52fb)
    @mesh.taper(0,0,0,~0.008,~0.005,~0.354,3,0xc99633fb)
    6.times ->(j)
      x = j%2 == 0 ? -~0.012 : ~0.012
      @mesh.taper(x,~0.258+~0.017*j,0,~0.005,~0.016,~0.036,4,j%2 == 0 ? 0xffce54fb : 0xffea8efb)

  -> build
    3.times ->(species)
      leaves()
      poppy() if species == 0
      lupine() if species == 1
      oats() if species == 2
      @mesh.upload(180+species)
      # A single, broad silhouette per planted tile in the overview.
      color = [0xff5430fb,0x9563fffb,0xffce53fb][species]
      @mesh.taper(0,0,0,~0.217,~0.119,~0.137,4,0x719b33fb)
      @mesh.taper(0,~0.115,0,~0.127,~0.097,~0.119,4,color)
      @mesh.upload(183+species)

# Pack each 8x8 patch independently. A brush or discovery only resamples
# affected pages. Groups consume pages in chart order so neither editing
# history nor hash insertion order affects the resulting instance indices.
+ Foliage
  ro :plants, :drawn, :rebuilt, :groups, :far

  -> new(@scene)
    @groups = {}
    @pages = [{},{},{}]
    @cells = []
    @plants = 0
    @drawn = 0
    @rebuilt = 0
    @far = false
    @dirty = {}
    Nursery.new(@scene.mesh).build

  -> sync(coast,level,voyage,editing)
    grid = level.grid
    changes = coast.edit_cells
    @rebuilt = 0
    if @width != grid.width || @depth != grid.depth
      @width = grid.width
      @depth = grid.depth
      @columns = (@width+7) / 8
      @cells = Array.new(grid.count,nil)
      @plants = 0
      @pages = [{},{},{}]
      @dirty = {0: true,1: true,2: true}
      changes = nil
    pages = {}
    limit = changes == nil ? grid.count : changes.size
    limit.times ->(j)
      i = changes == nil ? j : changes[j]
      field = level.flora[i]
      cell = nil
      if field != nil && (editing || voyage.seen[i])
        cell = [field[0],field[1],grid.heights[i]]
      old = @cells[i]
      if old != cell
        @plants -= old[1] if old != nil
        @plants += cell[1] if cell != nil
        @cells[i] = cell
        pages[i%grid.width / 8+(i / grid.width / 8)*@columns] = true
    pages.keys.each ->(page) bake(page,coast)
    @rebuilt = pages.size
    update()

  -> bake(page,coast)
    x0 = page%@columns*8
    z0 = page / @columns*8
    parts = {}
    [8,@depth-z0].min.times ->(dz)
      z = z0+dz
      [8,@width-x0].min.times ->(dx)
        x = x0+dx
        cell = @cells[z*@width+x]
        if cell != nil
          k = cell[0]
          y = coast.surfaces[cell[2]]
          parts[k] = [Tureal:PagePlacements.new,Tureal:PagePlacements.new] if parts[k] == nil
          Tureal:Scatter.cell(x,z,cell[1],k+1).each ->(p)
            parts[k][0].instance(p[0],y,p[1],p[2],p[3])
          parts[k][1].instance(x,y,z,~0.65+cell[1]*~0.056)
    3.times ->(k)
      if parts[k] != nil
        @pages[k][page] = [parts[k][0].matrices,parts[k][1].matrices]
        @dirty[k] = true
      elsif @pages[k].has_key?(page)
        @pages[k].delete(page)
        @dirty[k] = true

  -> update
    c = @scene.camera
    far = @scene.lod_enabled && c.height / c.span < (@far ? 34 : 29)
    if far != @far
      @far = far
      @dirty = {0: true,1: true,2: true}
    return if @dirty.size == 0
    3.times ->(k)
      if @dirty[k]
        layer = @pages[k]
        node = @groups[k]
        if layer.size == 0
          @scene.remove_group(node.group) if node != nil
          @groups.delete(k)
        else
          slot = (@far ? 183 : 180)+k
          if node == nil
            node = @scene.batch(slot)
            node.vertex_tags = true
            node.coverage("opaque",~0.0,true)
            # Swaying stems receive light but stay out of the stationary
            # lamp and bounce caches. They cast moving sun shadows.
            node.local_caster = false
            @groups[k] = node
          node.mesh_slot(slot)
          node.reset_motion
          ids = layer.keys.sort
          parts = ids.map ->(id) layer[id][@far ? 1 : 0]
          node.static_instances(parts)
    @drawn = @plants
    if @far
      @drawn = 0
      @cells.each ->(cell) @drawn += 1 if cell != nil
    @dirty = {}
