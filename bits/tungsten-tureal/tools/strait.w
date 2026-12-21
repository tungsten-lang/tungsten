use ../game/voyage

# Sculpt a chain of islands around a sheltered harbor. The two outer
# coasts each have a stranding, a lighthouse pair and a route via the narrows.
+ Strait
  ro :level, :voyage

  -> new
    @level = Tidelight:Island.new(80,72,30)
    @g = @level.grid
    # Centers and elliptical radii of the islands, reefs and offshore rocks.
    [[40,43,6,7],[40,34,4,7],[32,41,5,6],[20,38,7,5],
     [18,29,5,6],[25,29,4,4],[27,20,5,7],[35,21,4,5],
     [36,29,4,5],[48,45,6,5],[51,53,5,6],[61,53,6,7],
     [62,41,7,5],[65,30,6,6],[55,29,5,5],[54,22,5,4],
     [46,22,4,7],[45,30,4,4],[13,44,3,4],[9,24,4,8],
     [25,52,8,5],[32,56,6,4],[14,54,3,2],[58,13,7,4],
     [35,11,5,3],[42,8,3,2],[70,19,3,3],[71,55,3,4],
     [41,60,4,5],[6,34,2,2],[21,12,3,3]].each ->(p)
      island(p[0],p[1],p[2],p[3])
    # Leave distinct gaps for timber crossings and tidal routes.
    [[33,37,33,51],[27,34,27,45],[9,34,23,34],[29,14,29,26],
     [32,26,39,26],[46,39,46,51],[56,48,56,62],[57,47,70,47],
     [58,35,72,35],[60,23,60,34],[50,14,50,27],[42,27,42,34]].each ->(r)
      cut(r[0],r[1],r[2],r[3])
    west = [[40,44],[31,44],[31,39],[18,39],[18,30],[26,30],[26,21],[35,21],[35,31],[40,31],[40,44]]
    east = [[40,44],[50,44],[50,53],[61,53],[61,42],[65,42],[65,30],[54,30],[54,23],[45,23],[45,31],[40,31],[40,44]]
    trail = trace(west)+trace(east)
    trail.each ->(i)
      @g.tiles[i] = "g"
      @g.heights[i] = 0
      # Terrace the rock next to the paths. A sheer two-level wall can
      # hide the center of the adjacent tile at the isometric angle.
      x = i%80
      z = i / 80
      (-1..1).each ->(dx)
        (-1..1).each ->(dz)
          j = @g.index(x+dx,z+dz)
          @g.heights[j] = 1 if @g.heights[j] > 1
          @g.tiles[j] = "g" if @g.tiles[j] == "^"
    # A sheltered inlet below the flag, with a quay on its western bank.
    cut(40,45,41,52)
    cut(39,47,42,53)
    cut(37,48,43,52)
    cut(43,46,44,49)
    (37..43).each ->(x)
      (43..46).each ->(z)
        i = @g.index(x,z)
        @g.heights[i] = 0
        @g.tiles[i] = "g" if @g.tiles[i] != "."
    [[40,44,"H"],[36,44,"P"],[21,39,"B"],[18,30,"R"],[26,25,"P"],
     [35,21,"B"],[50,49,"P"],[61,53,"B"],[65,42,"R"],[54,30,"B"],
     [33,44,"~"],[27,39,"s"],[18,34,"s"],[29,21,"~"],[35,26,"s"],
     [46,44,"s"],[56,53,"~"],[61,47,"s"],[65,35,"~"],[60,30,"s"],
     [50,23,"~"],[42,31,"s"],[38,44,"f"],[23,39,"f"],[26,22,"f"],
     [47,44,"f"],[54,53,"f"],[65,38,"f"],[54,26,"f"]].each ->(p)
      @g.tiles[@g.index(p[0],p[1])] = p[2]
    [[39,45,"jetty",21],[38,43,"mill",3],[37,45,"mill",1],
     [22,40,"jetty",0],[30,41,"mill",4],[34,22,"camp",22],[17,31,"camp",16],
     [49,46,"mill",2],[52,54,"mill",22],[53,54,"mill",23],[60,54,"jetty",9],
     [64,41,"camp",12],[54,22,"jetty",11],[46,29,"mill",3],
     [41,47,"cutter",4],[40,46,"buoy",19],[43,49,"buoy",6],
     [11,36,"cutter",17],[32,17,"buoy",0],[59,34,"buoy",7],
     [55,50,"cutter",15],[45,40,"buoy",8],[30,37,"buoy",11]].each ->(p)
      i = @g.index(p[0],p[1])
      if ["cutter","buoy"].include?(p[2])
        @g.tiles[i] = "."
        @g.heights[i] = 0
      else
        @g.tiles[i] = "g"
      @level.props[i] = Tidelight:Prop.new(p[2],p[3],p[2] == "buoy" ? 70 : 115)
    # Author local cues at the quay, offshore buoy, camps and tidal reefs.
    [[39,45,"gulls",48,10,"day"],[40,46,"bell",42,9,"always"],
     [41,47,"breakers",50,12,"high"],[36,44,"chimes",40,6,"night"],
     [21,39,"bell",43,9,"night"],[35,21,"bell",45,11,"night"],
     [61,53,"bell",45,10,"night"],[54,30,"bell",45,10,"night"],
     [18,30,"gulls",45,10,"day"],[65,42,"gulls",45,10,"day"],
     [18,34,"wind",52,8,"low"],[50,23,"breakers",50,8,"always"]].each ->(s)
      @level.sounds[@g.index(s[0],s[1])] = Tidelight:Emitter.new(s[2],s[3],s[4],s[5])
    @voyage = Tidelight:Voyage.new(@level)
    traverse(trail)

  -> island(cx,cz,rx,rz)
    z = cz-rz-2
    while z <= cz+rz+2
      x = cx-rx-2
      while x <= cx+rx+2
        d = Math.hypot((x-cx).to_f / rx,(z-cz).to_f / rz)
        f = Math.sin(x*~0.79+z*~0.62)+Math.cos(z*~1.24-x*~0.51)
        t = d+~0.115*f+~0.07*Math.cos(x*~3.7+z*~4.13)
        i = @g.index(x,z)
        if i >= 0 && t < ~1.0
          height = t < ~0.3 ? 3 : (t < ~0.51 ? 2 : (t < ~0.78 ? 1 : 0))
          if height >= @g.heights[i]
            @g.heights[i] = height
            @g.tiles[i] = height == 3 ? "^" : (Math.cos(x*~1.51-z*~0.66)+Math.sin(i*~1.7) > ~0.67 ? "f" : "g")
        x += 1
      z += 1

  -> cut(x0,z0,x1,z1)
    (z0..z1).each ->(z)
      (x0..x1).each ->(x)
        i = @g.index(x,z)
        @g.tiles[i] = "."
        @g.heights[i] = 0

  -> trace(points)
    x = points[0][0]
    z = points[0][1]
    path = []
    points.each ->(p)
      while x != p[0] || z != p[1]
        x += x > p[0] ? -1 : 1 if x != p[0]
        z += z > p[1] ? -1 : 1 if z != p[1]
        path.push(@g.index(x,z))
    path

  # Exercise the shipping rules. Pick the farthest reachable prefix of
  # the planned trail within sight. Build a crossing only when blocked.
  -> traverse(path)
    k = 0
    while k < path.size
      target = path[k]
      raise "Exhausted time at step [k]" if @voyage.status != "sailing"
      if @voyage.bridge?(target) && @voyage.wood > 0 && @voyage.ap >= 2
        raise "Crossing" if !@voyage.command(target)
      elsif @voyage.routes.distance[target] > 0
        j = k
        while j+1 < path.size && j-k < 2 && @voyage.routes.distance[path[j+1]] > 0
          break if path[j+1]-path[j] != path[j]-@voyage.pos && j == k
          break if j > k && path[j+1]-path[j] != path[j]-path[j-1]
          j += 1
        raise "Walk" if !@voyage.command(path[j])
        k = j+1
      else
        raise "Turn" if !@voyage.command(-1)
    raise "Incomplete" if @voyage.status != "won"

GC.enable
chart = Strait.new
File.write("build/strait.isle",chart.level.encode)
File.write("build/strait.route",chart.voyage.log.join(" ")+"\n")
<< "Glass Strait, day [chart.voyage.day], [chart.voyage.ap] AP, [chart.voyage.lit] lights and [chart.voyage.rescued] rescues"
