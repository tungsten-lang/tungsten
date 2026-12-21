use voyage
in Tidelight

# A pin is local UI state. Only a confirmed move or dawn becomes a
# voyage command. Forecast again after every order, since discovery can
# open a shorter route. Never look up the contents of an unknown cell.
+ Course
  ro :target, :origin, :start_day, :version, :state, :path, :days
  ro :destination, :day, :remaining, :command, :cost, :today

  -> new(@voyage,@target)
    @grid = @voyage.level.grid
    @version = @voyage.log.size
    @origin = @voyage.pos
    @start_day = @voyage.day
    @destination = @target
    @path = []
    @days = []
    @today = 0
    @command = nil
    @cost = 0
    @state = "blocked"
    return if @target < 0 || @target >= @grid.count || @voyage.status != "sailing"
    if @target == @origin
      @state = "here"
      return
    scout = !@voyage.seen[@target]
    if !scout
      k = @grid.tiles[@target]
      if k == "M" || k == "~" || k == "^" || k == "."
        @state = k == "M" ? "market" : (k == "~" ? "shoal" : "blocked")
        return
    routes = Tureal:TimedRoutes.new(@grid)
    routes.search(@origin,@voyage.elapsed,@voyage.level.days*8) ->(n,time)
      arrival(n,time)
    if scout
      @destination = approach(routes)
      if @destination == @origin
        @state = "fog"
        return
    finish = routes.arrival[@destination]
    return if finish < 0
    @day = (finish-1) / 8+1
    @remaining = @day*8-finish
    @state = scout ? "scout" : "route"
    route = routes.path(@destination)
    # Draw the exact first leg chosen by the game's ordinary Dijkstra
    # search, including its tie breaking. Later legs are estimates.
    while @today < route.size && routes.arrival[route[@today]] <= @start_day*8
      @today += 1
    if @today == 0
      @command = -1
    else
      @command = route[@today-1]
      @cost = @voyage.routes.distance[@command]
      raise "Invalid course" if @cost < 1 || @cost > @voyage.ap
      @path = @voyage.routes.path(@command)
      @days = Array.new(@path.size,@start_day)
    route.drop(@today).each ->(n)
      @path.push(n)
      @days.push((routes.arrival[n]-1) / 8+1)
    @today = @days.count ->(d) d == @start_day

  -> current?(v)
    v == @voyage && @version == v.log.size && v.status == "sailing"

  # If the pin is in fog, use the closest reachable charted cell.
  # Ties prefer the earliest arrival, then row-major chart order.
  -> approach(routes)
    best = @origin
    distance = gap(best)
    routes.arrival.each_with_index ->(time,i)
      if time >= 0
        d = gap(i)
        if d < distance || (d == distance && time < routes.arrival[best])
          best = i
          distance = d
    best

  -> gap(i)
    w = @grid.width
    (i%w-@target%w).abs+(i / w-@target / w).abs

  -> arrival(i,time)
    return -1 if !@voyage.seen[i]
    k = @grid.tiles[i]
    cost = Rules.step(k,@grid.heights[i],@voyage.used[i],false)
    return -1 if cost == 0
    # Never split a step across days. A crew already on a refuge post
    # may leave at high tide. Only entry to the next bar is restricted.
    left = 8-time%8
    time += left if cost > left
    if k == "s" && @voyage.level.high_on?(time / 8+1)
      time = (@voyage.level.next_change(time / 8+1)-1)*8
    time+cost
