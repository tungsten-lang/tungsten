use ../lib/metal_map
use company
use miniatures
in Platte

+ Board
  ro :camera, :uploads, :scene, :metal

  -> new(assets,w,h,@metal)
    if @metal
      @scene = Tureal:MetalMap.new(w,h,assets+"/shaders",assets+"/shaders/prairie.metal")
    else
      @scene = Tureal:Scene.new(w,h,assets+"/shaders")
      @scene.fragment(3,assets+"/shaders/prairie.fs")
    @scene.sun = [-~0.76,~1.0,~0.27]
    @camera = @scene.camera
    @m = @scene.mesh
    @art = Miniatures.new(@m)
    @scene.sun_revision = 0
    @uploads = 0
    @keys = []
    @last = nil
    @trip = []
    @art.wagon(-~0.04,0,0,~0.94)
    @art.settler(~0.49,0,~0.17,0x246389ff)
    @m.upload(1)
    @cart = @scene.add(1,3)
    @freight = @scene.add(1,3)
    @freight.scale = ~0.57
    @freight.casts = false
    @wagons = []
    2.times ->(k)
      carrier = @scene.add(1,3)
      carrier.scale = ~0.58
      carrier.casts = false
      @wagons.push(carrier)
    @highway = @scene.add(3,3)
    @highway.visible = false
    # An ink wash extends beyond the playable disk when zooming out.
    @m.block(0,-~0.6,0,160,~0.56,160,0x325258fb)
    @m.upload(2)
    @scene.add(2,3)
    center(0,0,w,h,344)

  -> center(x,z,w,h,side)
    @camera.width = w
    @camera.height = h
    @camera.reset(x,z,[~12.9,h*~15.0 / (w-side)].max)
    @camera.turn(-~0.39)
    @camera.tilt(~0.707)
    @camera.pan(side*~0.5,-~48.0)

  -> focus(i,side)
    @camera.focus(@grid.xs[i],@v.height[i],@grid.zs[i])
    @camera.pan(side*~0.5,-~12.0)

  -> zoom(mx,my,d)
    old = @camera.span
    factor = [~0.3,~1.0-d*~0.09].max
    @camera.zoom([~18.0 / old,factor].min,~5.5)
    adjust = old / @camera.span-1
    @camera.pan((mx-@camera.width*~0.5)*adjust,(my-@camera.height*~0.5)*adjust)

  -> clamp(side)
    middle = @camera.sightline((@camera.width-side)*~0.5,@camera.height*~0.5)
    d = Math.hypot(middle.x,middle.z)
    if d > ~10.0
      @camera.focus(middle.x*~10.0 / d,0,middle.z*~10.0 / d)
      @camera.pan(side*~0.5,0)

  -> pick(x,y)
    @grid.pick(@camera,x,y,@v.height,@ceiling)

  -> sync(game,now)
    return if game == @last && game.revision == @revision
    fresh = game != @last
    @last = game
    @grid = game.grid
    @v = game.valley
    @ceiling = @v.height.max if fresh
    @revision = game.revision
    if @keys.empty?
      @grid.count.times ->(i)
        @scene.add(10+i,3)
        @keys.push(nil)
    if fresh || game.packing
      @trip = []
      @arrived = -1
    if !fresh && !game.packing && @arrived != game.wagon
      @trip = game.last_path
      @start = now
    @arrived = game.wagon
    paths = [game.road,game.lines[0].path,game.lines[1].path]
    changed = fresh || paths != @paths
    if changed
      @paths = paths
      @highway.visible = paths.any?(->(path) path.size > 1)
      if @highway.visible
        # A shared stretch of two routes only needs one deck.
        segments = {}
        paths.each ->(path)
          path.each_with_index ->(to,j)
            next if j == 0
            from = path[j-1]
            key = [from,to].min*@grid.count+[from,to].max
            next if segments.has_key?(key)
            segments[key] = true
            connect(from,to)
        @m.upload(3)
    @freight.visible = game.team
    game.lines.each_with_index ->(line,k) @wagons[k].visible = line.due > 0 && line.path.size > 1
    @grid.count.times ->(i)
      depot = game.lines.any?(->(line) line.cell == i && !line.path.empty?)
      key = [@v.seed,game.known[i],game.plots[i],game.staff[i],game.ranch.include?(i),game.visited.include?(i),game.harvested.include?(i),depot]
      next if key == @keys[i]
      @keys[i] = key
      changed = true
      parcel(game,i,depot)
      @m.upload(10+i)
      @uploads += 1
    @scene.sun_revision += 1 if changed

  # Half-segments meet at the shared edge. The higher bank sets the
  # bridge deck height over the river, even on a turn.
  -> deck(i)
    [@v.height[i],~0.34].max+~0.028

  -> connect(i,j)
    x = @grid.xs[i]
    z = @grid.zs[i]
    dx = @grid.xs[j]-x
    dz = @grid.zs[j]-z
    y = deck(i)
    dy = deck(j)-y
    bridge = @v.land[i] == "River" || @v.land[j] == "River"
    16.times ->(k)
      a = k / ~16.0
      b = a+(bridge ? ~0.058 : ~0.0625)
      u = dz*~0.087
      v = -dx*~0.087
      ax = x+dx*a
      az = z+dz*a
      bx = x+dx*b
      bz = z+dz*b
      c = bridge ? (k%2 == 0 ? 0xb07037ff : 0xd09b54ff) : 0xd7ac68ff
      @m.quad([ax+u,y+dy*a,az+v],[ax-u,y+dy*a,az-v],[bx-u,y+dy*b,bz-v],[bx+u,y+dy*b,bz+v],c)
      if bridge && k%4 == 0
        [-1,1].each ->(sign) @m.block(ax+sign*u,0,az+sign*v,~0.047,y+dy*a+~0.094,~0.047,0x734124ff)

  -> deliver(time,road,cart)
    limit = road.size-1
    step = time*~0.85
    step -= (step / (2*limit)).floor*2*limit
    reverse = step > limit
    step = limit*2-step if reverse
    k = [step.floor,limit-1].min
    t = step-k
    a = road[k]
    b = road[k+1]
    dx = @grid.xs[b]-@grid.xs[a]
    dz = @grid.zs[b]-@grid.zs[a]
    cart.place(@grid.xs[a]+t*dx,deck(a)+(deck(b)-deck(a))*t+~0.008,@grid.zs[a]+t*dz)
    cart.yaw = Math.atan2(-dz,dx)+(reverse ? ~3.14159265 : ~0.0)

  -> location(i)
    plot = @last.plots[i]
    offset = plot == "" && i != @v.fort && !@v.sites.has_key?(i) && @v.land[i] == "Prairie" ? ~0.0 : ~0.595
    [@grid.xs[i],@v.height[i]+~0.025,@grid.zs[i]+offset]

  -> draw(game,time,side)
    sync(game,time)
    pos = location(game.wagon)
    if @trip.size > 1
      progress = (time-@start)*~6.5
      j = progress.floor
      if j < @trip.size-1
        amt = progress-j
        a = location(@trip[j])
        b = location(@trip[j+1])
        3.times ->(u) pos[u] = a[u]+(b[u]-a[u])*amt
        pos[1] += ~0.155*Math.sin(amt*~3.14159265)
      else
        @trip = []
      @scene.sun_revision += 1
    @cart.place(pos[0],pos[1],pos[2])
    deliver(time,game.road,@freight) if game.team
    @wagons.each_with_index ->(cart,k)
      deliver(time+~0.9+k,game.lines[k].path,cart) if cart.visible
    w = @camera.width-side
    h = @camera.height
    if @metal
      @scene.draw(time,w,~24.0)
    else
      @scene.uniform(3,"framing",[w*~0.5,h*~0.5,w,h])
      @scene.render(time,0,0,~24.0)

  -> parcel(g,i,depot)
    x = @grid.xs[i]
    z = @grid.zs[i]
    y = @v.height[i]
    n = @v.roll(i,9)
    seen = g.known[i]
    kind = @v.land[i]
    soil = [0xb9bb58fc,0xa7b754fc,0xc2bf61fc,0xb6be65fc,0xbaae4ffc][n%5]
    soil = 0x92a64dfc if @v.banks[i]
    soil = 0x809846fc if kind == "Pines"
    soil = 0xbc925cfc if kind == "Bluff"
    soil = 0xb18045fc if g.ranch.include?(i)
    water = kind == "River"
    soil = 0x3eacaefd if water
    soil = 0x526e6afb if !seen
    edge = !seen ? 0x405b5bff : (water ? soil : 0x898047ff)
    cuts = @grid.corners
    6.times ->(k)
      a = cuts[k]
      b = cuts[(k+1)%6]
      u = [x+a[0],y,z+a[1]]
      v = [x+b[0],y,z+b[1]]
      p = [x+a[0]*~0.978,y,z+a[1]*~0.978]
      q = [x+b[0]*~0.978,y,z+b[1]*~0.978]
      @m.tri([x,y,z],p,q,soil)
      @m.quad(p,u,v,q,edge)
      bottom = y-~0.065
      @m.quad(u,[u[0],bottom,u[2]],[v[0],bottom,v[2]],v,seen ? 0x997343ff : edge)
      @m.quad([u[0],bottom,u[2]],[u[0],-~0.05,u[2]],[v[0],-~0.05,v[2]],[v[0],bottom,v[2]],seen ? 0xb69060ff : edge)
    return if !seen
    if water
      # Foam and stones trace the water side of the land boundaries.
      @grid.neighbors(i).each ->(j)
        next if @v.land[j] == "River"
        dx = (@grid.xs[j]-x)*~0.5
        dz = (@grid.zs[j]-z)*~0.5
        6.times ->(k)
          f = (k-~2.5)*~0.185
          width = ~0.92-@v.roll(i+k,j)*~0.001
          px = x+dx*width+dz*f
          pz = z+dz*width-dx*f
          @m.taper(px,y,pz,~0.115,~0.108,~0.009,6,0x7acdb2ff)
          @art.boulder(px,y,pz,~0.097) if (n+j+k)%4 == 0
      return
    plot = g.plots[i]
    if depot
      @art.banner(x+~0.55,y,z-~0.09,~1.06,0x206a68ff)
      @art.cabin(x-~0.21,y,z-~0.2,~0.88,0xf2d186ff,0x22706aff) if plot == ""
    if i == @v.fort || i == @v.rival
      @art.fort(x,y,z,i == @v.rival)
    elsif g.ranch.include?(i)
      @art.banner(x,y,z,~0.82,0xa22d21ff)
      @art.fence(x-~0.38,y,z+~0.26)
    elsif plot != ""
      @art.works(plot,x,y,z)
      @art.settler(x-~0.44,y,z+~0.37,0xbe391bff) if g.staff[i]
    elsif @v.sites.has_key?(i) && !g.visited.include?(i)
      @art.wagon(x-~0.12,y,z-~0.18,~0.72)
      @art.settler(x+~0.33,y,z+~0.19,0xc73619ff)
      @art.banner(x+~0.37,y,z-~0.21,~0.88,0xffad26ff)
    elsif kind == "Pines"
      8.times ->(k)
        t = ~2.4*k+n
        r = ~0.24*Math.sqrt(k)
        @art.fir(x+r*Math.cos(t),y,z+r*Math.sin(t),~0.51+@v.roll(i,k)*~0.008,k+n)
    elsif kind == "Bluff"
      @art.boulder(x-~0.18,y,z-~0.18,~0.69+n*~0.004)
      @art.boulder(x+~0.33,y,z+~0.05,~0.57)
      @art.boulder(x-~0.23,y,z+~0.39,~0.31)
      @art.fir(x+~0.37,y,z-~0.37,~0.54,0)
    elsif n%3 != 0
      @art.cottonwood(x-~0.46,y,z-~0.27,~0.45+n*~0.004,n)
      @art.cottonwood(x-~0.19,y,z-~0.45,~0.42,n+1)
    if !g.harvested.include?(i) && plot == ""
      32.times ->(k)
        a = n+~2.39996*k
        r = ~0.14*Math.sqrt(k+1)
        px = x+Math.cos(a)*r
        pz = z+Math.sin(a)*r
        h = ~0.03+~0.023*(k%4)
        @m.taper(px,y,pz,~0.032,0,h,4,k%7 == 0 ? 0xffe4aaff : (k%2 == 0 ? 0x708334ff : 0xe6cf65ff))
