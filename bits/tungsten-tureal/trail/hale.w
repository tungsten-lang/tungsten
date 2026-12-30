in Platte

# Hale uses public prices, established routes and holdings. It does
# not inspect the player's inventory, unrevealed terrain or future rolls.
+ Hale
  ro :cash, :tools, :flour, :wood, :ore, :last, :sales

  -> new
    @cash = 3
    @tools = 3
    @flour = 4
    @wood = 6
    @ore = 2
    @last = "Preparing for the fort"
    @sales = [0,0,0]

  -> produce(g)
    @wood += 2
    @ore += 1
    @flour += 1
    g.ranch.each ->(i)
      next if i == g.valley.rival
      case g.valley.land[i]
      when "Pines"
        @wood += 2
      when "Bluff"
        @ore += 1
      else
        @flour += 1
    if @wood >= 2 && @ore >= 1 && @tools < 6
      @wood -= 2
      @ore -= 1
      @tools += 1

  # A guaranteed contract is valuable, but a rich competing route
  # offers both cash and a chance to depress the player's next quote.
  -> destination(g)
    best = -1
    score = -1
    if g.reserved != g.deadline && @tools >= 3
      best = 0
      score = g.prices[3]+6
    g.lines.each_with_index ->(line,k)
      next if (k == 0 ? @flour : @wood) < line.lot
      value = line.quote+(line.path.empty? ? -7 : (line.crew ? 6 : 2))
      if value > score
        score = value
        best = k+1
    best

  -> plan(g)
    d = destination(g)
    return "Restock the depot" if d < 0
    d == 0 ? "Ship tools to the fort" : "Undercut "+g.lines[d-1].partner

  -> trade(g,d)
    if d < 0
      @last = "Hale is rebuilding stock."
      return false
    @sales[d] += 1
    if d == 0
      @tools -= 3
      @cash += g.prices[3]
      g.prices[3] = [2,g.prices[3]-2].max
      @last = "Hale ships to the fort. Tool prices fall."
    else
      line = g.lines[d-1]
      @flour -= line.lot if d == 1
      @wood -= line.lot if d == 2
      @cash += line.quote
      line.compete
      @last = "Hale undercuts [line.partner]. New rate $[line.quote]."
    true

  -> buy_land
    return false if @cash < 4
    @cash -= 4
    true

  -> score(g,i)
    kind = g.valley.land[i]
    # Scarce inputs, a nearby town frontier and access to new markets.
    value = kind == "Bluff" ? (@ore < 3 ? 16 : 3) : (kind == "Pines" ? (@wood < 7 ? 15 : 6) : 5)
    near = 12
    g.towns.each ->(town) near = [near,g.grid.distance(i,town)].min
    value += [0,8-near].max*2
    g.lines.each ->(line)
      next if line.path.empty?
      value += 5 if g.grid.distance(i,line.cell) <= 2
      value += 8 if line.crew && ((line.cargo == 1 && kind == "Pines") || (line.cargo == 5 && kind == "Prairie"))
    value*100+g.valley.roll(i,51)
