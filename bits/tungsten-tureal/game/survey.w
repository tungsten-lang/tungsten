use ../lib/grid
in Tidelight

+ Rules
  -> .step(kind, height, collected, high = false)
    return 0 if ".~^M".include?(kind) || (high && kind == "s")
    return 2 if (kind == "f" && !collected) || height >= 2
    1

# Necessary conditions, deliberately optimistic. Never reject a playable
# chart just because a particular suggested route would miss its deadline.
+ Survey
  ro :issues, :min_actions, :min_bridges, :min_trades, :timber, :rescues, :lights, :flats

  -> new(@grid, days)
    @issues = []
    @min_actions = 0
    @min_bridges = 0
    @min_trades = 0
    @timber = 1
    homes = @grid.tiles.count ->(t) t == "H"
    @lights = @grid.tiles.count ->(t) t == "B"
    @rescues = @grid.tiles.count ->(t) t == "R"
    @flats = @grid.tiles.count ->(t) t == "s"
    prisms = @grid.tiles.count ->(t) t == "P" || t == "M"
    @issues.push("Place exactly one harbor") if homes != 1
    @issues.push("Place a beacon or rescue camp") if @lights + @rescues == 0
    @issues.push("Each extra beacon needs a prism") if prisms + 1 < @lights
    if homes == 1 && @lights + @rescues > 0
      inspect_routes(@grid.tiles.index("H"), @lights, days)

  -> inspect_routes(home, lights, days)
    crossing = []
    outbound = []
    cleared = []
    i = 0
    while i < @grid.count
      k = @grid.tiles[i]
      h = @grid.heights[i]
      crossing.push(".^M".include?(k) ? -1 : (k == "~" ? 1 : 0))
      outbound.push(k == "~" ? 3 : Rules.step(k,h,false))
      cleared.push(k == "~" ? 1 : Rules.step(k,h,true))
      i += 1
    bridges = Tureal:Routes.new(@grid,home,crossing,@grid.count,true).distance
    # One free timber plus two per reachable grove. A stand behind the next
    # unbuildable shoal cannot contribute until a nearer one is harvested.
    forests = []
    i = 0
    while i < @grid.count
      forests.push(bridges[i]) if @grid.tiles[i] == "f" && bridges[i] >= 0
      i += 1
    forests.sort.each ->(cost)
      @timber += 2 if cost <= @timber
    # First visits pay for every grove and bridge on a simple outward path.
    # On the way back assume all bridges and forests are already cleared.
    outward = Tureal:Routes.new(@grid,home,outbound,@grid.count * 3).distance
    back = Tureal:Routes.new(@grid,home,cleared,@grid.count * 2).distance
    prism_steps = []
    prism_bridges = []
    free_prisms = 0
    rescue_steps = 0
    i = 0
    while i < @grid.count
      if @grid.tiles[i] == "M"
        # A trade costs one action from any neighboring cell. Minimize
        # travel and bridges separately to keep both bounds optimistic.
        access = @grid.neighbors(i).select ->(j) bridges[j] >= 0
        if access.size > 0
          costs = access.map ->(j) outward[j]+back[j]-cleared[j]+cleared[home]+1
          prism_steps.push(costs.min)
          prism_bridges.push(access.map(->(j) bridges[j]).min)
      elsif "BPR".include?(@grid.tiles[i])
        if bridges[i] < 0
          if @grid.tiles[i] != "P"
            @issues.push("Isolated site at [i % @grid.width + 1], [i / @grid.width + 1]")
        else
          steps = outward[i] + back[i] - cleared[i] + cleared[home]
          if @grid.tiles[i] == "P"
            free_prisms += 1
            prism_steps.push(steps)
            prism_bridges.push(bridges[i])
          else
            require_route(steps,bridges[i])
            # Only one stranded crew can travel with the keeper. Every
            # rescue therefore needs its own port-to-port trip. Charge
            # shared one-time construction and harvesting at most once.
            if @grid.tiles[i] == "R"
              rescue_steps += 2 * back[i] - cleared[i] + cleared[home]
      i += 1
    # A chart may have optional ruins. Only the closest lights-1 of them
    # are necessary in each bound, even if these are different subsets.
    if lights > 1 && prism_steps.size >= lights - 1
      require_route(prism_steps.sort[lights - 2],prism_bridges.sort[lights - 2])
    elsif lights > 1 && @issues.size == 0
      @issues.push("Too few reachable prism sources")
    # Each light, required prism and return to port costs at least one step.
    # Building and entering each required crossing costs another three.
    require_route(rescue_steps + 2 * @min_bridges, @min_bridges)
    sites = lights > 0 ? 2 * lights - 1 : 0
    returns = @rescues > 0 ? @rescues : 1
    require_route(sites + @rescues + returns + 3 * @min_bridges, @min_bridges)
    @min_trades = [0,lights-1-free_prisms].max
    wood = @min_bridges+@min_trades
    @issues.push("Need [wood] wood, only [@timber] reachable") if wood > @timber
    @issues.push("Need at least [@min_actions] AP, have [days * 8]") if @min_actions > days * 8

  -> require_route(steps,bridges)
    @min_actions = steps if steps > @min_actions
    @min_bridges = bridges if bridges > @min_bridges
