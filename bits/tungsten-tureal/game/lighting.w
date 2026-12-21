use ../lib/scene
use lamp_layer
in Tidelight

# The beams use the same axis for the cone in the air, its footprint on
# solid ground and the glints at sea. Game state owns which lamps are lit.
+ Lighting
  ro :preview, :active, :layer

  -> new(@scene,@assets)
    @preview = 0
    @active = 0
    @layer = LampLayer.new(@scene)
    @shafts = []
    @lamps = []
    @towers = []
    @nearest = []
    @harbor = nil
    @hand = Tureal:Light.new(~2.8,[~0.76,~0.31,~0.076]).emitter(~0.09)
    @port = Tureal:Light.new(~4.0,[~3.0,~1.35,~0.36]).emitter(~0.12)

  -> build(coast,grid,voyage,editing,@preview)
    @towers = []
    @harbor = nil
    i = 0
    while i < grid.count
      k = grid.tiles[i]
      if k == "B" && (editing ? @preview > 0 : voyage.used[i])
        @towers.push([i % grid.width,coast.altitude(grid,i)+~1.65,i / grid.width,i])
      elsif k == "H"
        @harbor = @port.place(i % grid.width,coast.altitude(grid,i)+~0.67,i / grid.width + ~0.52)
      i += 1
    @nearest = @towers
    @focus = nil
    @active = [8,@towers.size].min
    geometry() if @active > 0 && @shafts.size == 0
    while @shafts.size < @active
      node = @scene.add(147,64)
      node.coverage("add")
      node.casts = false
      node.reflects = false
      @shafts.push(node)
      @lamps.push(Tureal:Light.new(~10.0,[~38.0,~22.0,~6.2],~4.0,~10.0).emitter(~0.42))
    @shafts.each_with_index ->(node,j) node.visible = j < @active

  # Slice the mist at 1/16 tile intervals. Trim each slice to the cone
  # and the lamp halo to limit overdraw at close zoom.
  -> geometry
    @scene.fragment(64,@assets + "/shaders/shaft.fs")
    m = @scene.mesh
    88.times ->(i)
      y = (i-~70.5)/~16.0
      a = [(-y-~0.24)/~0.47,~8.99].min
      a = [a,~0.0].max
      b = [[(-y+~0.24)/~0.13,~9.0].min,a].max
      left = ~0.25+~0.18*a
      right = ~0.25+~0.18*b
      if y.abs < ~1.0
        a = -~1.0
        b = [b,~1.0].max
        left = ~1.0
        right = [right,~1.0].max
      if b > a
        m.quad([a,y,-left],[a,y,left],[b,y,right],[b,y,-right],0xffffffff)
    m.upload(147)

  -> update(time,lantern)
    @scene.lights.clear
    @scene.lights.push(@layer.preview) if @layer.preview != nil
    if @scene.night > 0
      @scene.lights.push(@harbor) if @harbor != nil
      if lantern != nil
        @hand.place(lantern[0],lantern[1],lantern[2])
        @scene.lights.push(@hand)
    # The largest editor charts can contain thousands of towers. Select
    # the closest eight on a change of camera cell, independent of zoom.
    if @towers.size > 8
      c = @scene.camera
      cell = [c.x.round,c.z.round]
      if @focus != cell
        @focus = cell
        @nearest = @towers.sort_by ->(p)
          dx = p[0]-cell[0]
          dz = p[2]-cell[1]
          dx*dx+dz*dz
    @active.times ->(i)
      p = @nearest[i]
      angle = time*~0.57 + p[3]*~2.39996323
      @shafts[i].place(p[0],p[1],p[2])
      @shafts[i].yaw = -angle
      @shafts[i].light_index = @scene.lights.size
      lamp = @lamps[i]
      lamp.place(p[0],p[1],p[2])
      lamp.aim(Math.cos(angle),-~0.30,Math.sin(angle))
      @scene.lights.push(lamp)
