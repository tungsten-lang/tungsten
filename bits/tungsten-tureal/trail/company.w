use valley
use freight
use hale
in Platte

+ Company
  ro :valley, :grid, :week, :orders, :people, :food, :wood, :ore, :tools, :cash
  ro :shipped, :competition, :wagon, :gear, :plots, :staff, :known, :towns
  ro :outcome, :packing, :log, :message, :routes, :last_path, :market, :visited
  ro :ranch, :history, :contacts, :specialist, :prices, :harvested, :revision
  ro :road, :team, :weeks, :leader, :roster, :reserved
  ro :lines, :flour, :hale

  -> new(seed,roster = nil,classic = 0)
    @valley = Valley.new(seed)
    @grid = @valley.grid
    @roster = roster || [0]
    @week = 1
    @orders = 3
    @people = 4
    @food = 25
    @wood = 12
    @ore = 0
    @tools = 2
    @cash = 12
    @shipped = 0
    @competition = 0
    @classic = classic
    @hale = Hale.new
    @flour = 0
    @lines = [FreightLine.new("Willow Landing","Ada",@valley.origins[3],5,4,"flour",1,2,13),
      FreightLine.new("Iron Crossing","Mara",@valley.origins[2],1,5,"timber",2,4,8)]
    @reserved = 0
    @market = false
    @prices = [4,5,5,7]
    @plots = Array.new(@grid.count,"")
    @staff = Array.new(@grid.count,false)
    @harvested = []
    @contacts = []
    @specialist = false
    @ranch = [@valley.rival]
    @towns = []
    @history = []
    @weeks = []
    @road = []
    @team = false
    @log = []
    @last_path = []
    @packing = true
    @outcome = ""
    @revision = 0
    @gear = [true,true,true,false,false,false]
    @message = "Pack your wagon for the journey west."
    choose(0)

  -> choose(n)
    @leader = n
    @wagon = @valley.origins[n]
    @known = Array.new(@grid.count,false)
    @visited = n == 0 ? [] : [@wagon]
    reveal(@wagon,3)
    reveal(@valley.fort,1)
    reveal(@valley.rival,1)
    plan()

  -> name
    ["Pioneer","Eli","Mara","Ada"][@leader]

  -> perk
    ["Start in the central meadows","Buildings cost 1 less timber","Forge an extra tool each working week","Earn $2 more on market sales"][@leader]

  # Only a same-valley replay carries introductions forward.
  -> repack
    unlocked = []
    ["Pioneer","Eli","Mara","Ada"].each_with_index ->(person,k)
      unlocked.push(k) if @roster.include?(k) || @contacts.include?(person)
    Company.new(@valley.seed,unlocked)

  -> supplies
    [["Crosscut saw",35,"+1 timber per logging camp"],
      ["Seed grain",40,"+1 grain per farm"],
      ["Hemp rope",25,"Cross rivers at normal cost"],
      ["Compass",30,"Scout farther and see more"],
      ["Coffee",20,"Better prices and a favor"],
      ["Smith's kit",45,"Start with 4 ore and 3 tools"]]

  -> weight
    total = 0
    supplies().each_with_index ->(s,i)
      total += s[1] if @gear[i]
    total

  -> reveal(cell,radius)
    @grid.around(cell,radius).each ->(i) @known[i] = true

  -> plan
    costs = []
    @valley.land.each_with_index ->(kind,i)
      step = kind == "River" ? (@gear[2] ? 1 : 3) : (kind == "Bluff" ? 2 : 1)
      costs.push(@ranch.include?(i) ? 0 : step)
    @routes = Tureal:Routes.new(@grid,@wagon,costs,@gear[3] ? 6 : 4)

  -> workers
    working = @staff.count ->(assigned) assigned
    @lines.each ->(line) working += 1 if line.crew
    working+(@team ? 1 : 0)

  -> beds
    @towns.size*4+@plots.select(->(p) p == "Cottage").size*3

  -> surveyed
    @known.count ->(visible) visible

  -> local?(cell)
    @towns.any?(->(t) @grid.distance(cell,t) <= 2)

  -> weather
    return "Frost" if @week >= 36
    n = @valley.roll(@week,30)
    n < 15 ? "Dry" : (n > 81 ? "Rain" : "Clear")

  -> date
    names = ["March","April","May","June","July","August","September","October","November","December"]
    names[(@week-1) / 4]

  -> tile(i)
    return "Uncharted" if !@known[i]
    return "Fort Kearny" if i == @valley.fort
    return "Hale Freight" if @ranch.include?(i)
    return ["Broken axle","The smith","Coffee camp"][["Axle","Smith","Coffee"].index(@valley.sites[i])] if @valley.sites.has_key?(i) && !@visited.include?(i)
    return "Cottonwood" if i == @towns[0]
    return "Outpost [@towns.index(i)+1]" if @towns.include?(i)
    return @plots[i] if @plots[i] != ""
    return "River meadow" if @valley.land[i] == "Prairie" && @valley.banks[i]
    @valley.land[i] == "River" ? "Platte River" : @valley.land[i]

  -> grain(i)
    base = 4+(@valley.banks[i] ? 1 : 0)+(@gear[1] ? 1 : 0)
    base+(weather() == "Rain" ? 1 : (weather() == "Dry" ? -1 : (weather() == "Frost" ? -2 : 0)))

  -> lumber
    @gear[0] ? 4 : 3

  # Production is simultaneous. All mines and camps supply the workshops
  # before any inputs are spent. This same projection drives the ledger.
  -> forecast
    return @estimate if @estimated == @revision
    grain = -@people
    timber = 0
    iron = 0
    shops = 0
    mills = 0
    @plots.each_with_index ->(plot,i)
      next if !@staff[i]
      case plot
      when "Farm"
        grain += self.grain(i)
      when "Logging camp"
        timber += lumber()
      when "Iron pit"
        iron += 2
      when "Forge"
        shops += 1
      when "Mill"
        mills += 1
    active = [shops,(@wood+timber) / 2,@ore+iron].min
    bonus = @specialist && active > 0 ? 1 : 0
    # Feed people first. Keep one more week of grain before milling.
    milled = [mills,[@food+grain-@people,0].max / 3].min
    missing = [0,-(@food+grain)].max
    baked = [@flour,(missing+1) / 2].min
    delta = [grain-3*milled+2*baked,timber-2*active,iron-active,active+bonus,shops-active,2*milled-baked,0,[],baked]
    # Both wagons use the same post-production inventory. An inbound
    # load is available to the other route starting next week.
    stock = [@food,@wood,@ore,@tools,0,@flour]
    @lines.each ->(line)
      k = line.cargo
      send = @week+line.duration <= 40 && line.ready?(stock[k]+delta[k])
      delta[7].push(send ? line.quote : nil)
      delta[k] -= line.lot if send
    @lines.each ->(line)
      if line.due == @week
        delta[6] += line.invoice
        delta[line.reward] += line.quantity
    @estimated = @revision
    @estimate = delta

  -> delivery?
    @team && @tools+forecast()[3] >= 3

  -> hint
    return "Choose up to 100 lb of gear." if @packing
    return "Found a town on open prairie." if @towns.empty?
    return "A family will leave. Buy or gather grain." if @food+forecast()[0] < 0
    return "The town will bake [forecast()[8]] flour to cover a grain shortage." if forecast()[8] > 0
    return "Select prairie to start a farm." if !@plots.include?("Farm")
    return "Select pines for a logging camp." if !@plots.include?("Logging camp")
    return "Build an iron pit on a bluff." if !@plots.include?("Iron pit")
    return "Build a forge on prairie." if !@plots.include?("Forge")
    return "Scout to Fort Kearny for trade." if !@market
    return "Bid at the Market to protect the frontier." if @week == deadline() && @reserved < @week
    return "Stock 2 timber and 1 ore for each forge." if forecast()[4] > 0
    return "Build cottages or found an outpost." if @people >= beds() && @people < 9
    return "Hire families at a town." if @people < 9 && @shipped >= 8
    return "Visit Ada or Mara to open regional routes." if @team && !@lines.any?(->(line) @visited.include?(line.cell))
    return "The teamster will deliver 3 tools for $6." if delivery?()
    return "Send 3 tools from the Market." if @tools >= 3 && @shipped < 8
    "Grow to 9 families and ship 8 lots."

  -> price(k)
    @prices[k]+(@gear[4] ? 1 : 0)+(@leader == 3 ? 2 : 0)

  -> sale(k)
    ["6 grain","4 timber","3 ore","3 tools"][k]

  # Hale gets the next slot at the fort unless the player has already
  # supplied that month's requisition. The opportunity costs a full order.
  -> deadline
    @week <= 8 ? 8 : ((@week+3) / 4)*4

  -> request
    [[0,12,"grain"],[1,8,"timber"],[2,5,"ore"]][(deadline() / 4-2)%3]

  -> claim
    return -1 if @week < 5 || @reserved == deadline() || @outcome != ""
    return @target if @target_revision == @revision
    best = -1
    score = -100000
    @ranch.each ->(h)
      @grid.neighbors(h).each ->(i)
        next if @ranch.include?(i) || @plots[i] != "" || @valley.sites.has_key?(i)
        next if i == @wagon || i == @valley.fort || @valley.land[i] == "River" || local?(i) || @road.include?(i)
        next if @lines.any?(->(line) line.path.include?(i))
        value = @week <= @classic ? -(@grid.distance(i,@valley.start)*100+@valley.roll(i,51)) : @hale.score(self,i)
        if value > score
          best = i
          score = value
    @target_revision = @revision
    @target = best

  -> plot_cost(name)
    discount = @leader == 1 ? 1 : 0
    case name
    when "Farm","Iron pit"
      3-discount
    when "Forge"
      5-discount
    when "Cottage","Mill"
      4-discount
    else
      0

  -> job(name)
    ["Farm","Iron pit","Forge","Logging camp","Mill"].include?(name)

  -> yield_text(name,i)
    case name
    when "Farm"
      "+[grain(i)] grain each week"
    when "Logging camp"
      "+[lumber()] timber each week"
    when "Iron pit"
      "+2 ore each week"
    when "Forge"
      "2 timber + 1 ore for 1 tool"
    when "Mill"
      "3 surplus grain make 2 flour. Each flour covers 2 missing grain"
    when "Cottage"
      "Room for 3 more families"
    else
      "Room for 4 families"

  -> freight_path(i,destination = nil)
    costs = []
    @valley.land.each_with_index ->(kind,j)
      costs.push(@ranch.include?(j) ? 0 : (kind == "River" ? 4 : (kind == "Bluff" ? 3 : 1)))
    Tureal:Routes.new(@grid,i,costs,@grid.count*4).path(destination || @valley.fort)

  -> line_path(line)
    return [] if @towns.empty?
    home = @towns[0]
    return [home] if home == line.cell
    path = freight_path(home,line.cell)
    path.empty? ? [] : [home]+path

  -> freight_options
    rows = []
    return rows if @packing || @outcome != ""
    @lines.each_with_index ->(line,k)
      if line.path.empty?
        need = @visited.include?(line.cell) ? "" : "Meet [line.partner] at the marked camp"
        need = "Found Cottonwood first" if @towns.empty?
        need = "Need 4 timber and $5" if need == "" && (@wood < 4 || @cash < 5)
        need = "No route through Hale land" if need == "" && line_path(line).empty?
        rows.push(["link[k]","Open route","4 timber and $5",need])
      else
        need = !line.crew && workers() >= @people ? "Hire or free a family first" : ""
        rows.push(["crew[k]",line.crew ? "Pause route" : "Run route",line.crew ? "Release one family" : "Assign one family",need])
      rows.push(["keep[k]",line.protect ? "Ship all" : "Keep [line.lot]","Keep one load at home",line.path.empty? ? "Open this route first" : ""])
    rows

  # One source for availability, explanations, mouse orders and replay.
  # IDs are stored with their cell, independent of changing UI labels.
  -> options(i)
    choices = []
    return choices if i < 0 || i >= @grid.count || @packing || @outcome != ""
    kind = @valley.land[i]
    plot = @plots[i]
    can_walk = @routes.distance[i] > 0
    if i != @wagon && !@ranch.include?(i)
      text = can_walk ? "Scout here" : "Out of reach"
      detail = can_walk ? "Survey along the route" : "Move closer in stages"
      choices.push(["move",text,detail,can_walk ? "" : detail])
    return choices if !@known[i] || @ranch.include?(i)
    if i == @valley.fort
      if @market
        choices.push(["ship","Ship 3 tools","Earn $[price(3)] and 1 contract",@tools < 3 ? "Need 3 tools" : ""])
      return choices
    if @valley.sites.has_key?(i) && !@visited.include?(i)
      return choices if @wagon != i
      case @valley.sites[i]
      when "Axle"
        chance = @gear[0] ? 95 : 45
        choices.push(["repair","Mend the axle","[chance]% chance of $14",""])
        choices.push(["strip","Salvage boards","Gain 6 timber for certain",""])
      when "Smith"
        choices.push(["smith","Hire Mara Vale","$6   /   +1 tool per active week",@cash < 6 ? "Need $6" : ""])
        choices.push(["iron","Take a delivery","Receive 5 ore",""])
      when "Coffee"
        choices.push(["host","Brew for the crew","Gain 2 tools and $12",@gear[4] ? "" : "Requires packed coffee"])
        choices.push(["meal","Share a meal","Receive 9 grain",""])
      return choices
    if plot == "Town"
      need = @people >= beds() ? "Add a cottage first" : (@food < 6 || @cash < 4 ? "Need 6 grain and $4" : "")
      choices.push(["hire","Welcome a family","6 grain   /   $4",need])
      if i == @towns[0] && @market
        if @road.empty?
          need = @wood < 6 || @cash < 8 ? "Need 6 timber and $8" : ""
          need = "No route to the fort" if need == "" && freight_path(i).empty?
          choices.push(["road","Build freight road","6 timber   /   $8 to the fort",need])
        else
          need = !@team && workers() >= @people ? "Hire or free a family first" : ""
          choices.push(["team",@team ? "Recall teamster" : "Assign teamster","Ship 3 tools per week for $6",need])
      return choices
    if job(plot)
      need = !@staff[i] && workers() >= @people ? "No idle family" : ""
      choices.push(["work",@staff[i] ? "Release worker" : "Assign a family",yield_text(plot,i),need])
      choices.push(["remove","Dismantle","Recover [plot_cost(plot) / 2] timber",""])
      return choices
    return choices if plot != ""
    if kind == "Prairie" && @wagon == i && !local?(i)
      need = @towns.empty? || (@wood >= 8 && @cash >= 6) ? "" : "Need 8 timber and $6"
      choices.push(["found",@towns.empty? ? "Found Cottonwood" : "Found outpost",@towns.empty? ? "Free   /   room for 4 families" : "8 timber   /   $6   /   +4 beds",need])
    if local?(i)
      names = []
      names = ["Farm","Forge","Cottage","Mill"] if kind == "Prairie"
      names = ["Iron pit"] if kind == "Bluff"
      names = ["Logging camp"] if kind == "Pines"
      names.each ->(name)
        cost = plot_cost(name)
        need = @wood < cost ? "Need [cost] timber" : ""
        detail = cost == 0 ? "Free" : "[cost] timber"
        detail += job(name) ? (workers() < @people ? "   /   1 family" : "   /   starts idle") : "   /   +3 beds"
        choices.push([name,name,detail,need])
    if i == @wagon && !@harvested.include?(i)
      prize = kind == "Pines" ? "5 timber" : (kind == "Bluff" ? "3 ore" : "5 grain")
      choices.push(["gather","Gather [prize]","Once on this hex",""])
    choices

  -> trade_options
    rows = []
    return rows if !@market || @outcome != "" || @packing
    4.times ->(k)
      count = [@food,@wood,@ore,@tools][k]
      need = count < [6,4,3,3][k] ? "Short of [sale(k)]" : ""
      title = k == 3 ? "Ship 3 tools" : "Sell [sale(k)]"
      rows.push([k == 3 ? "ship" : "sell[k]",title,"Earn $[price(k)]"+(k == 3 ? "   /   +1 contract" : ""),need])
    rows.push(["buy","Buy 8 grain","Costs $5",@cash < 5 ? "Need $5" : ""])
    rows.push(["boards","Buy 5 timber","Costs $6",@cash < 6 ? "Need $6" : ""])
    if @week >= 5 && @reserved != deadline()
      r = request()
      goods = "[r[1]] [r[2]]"
      need = [@food,@wood,@ore][r[0]] < r[1] ? "Need [goods] to block Hale" : ""
      rows.push(["bid","Bid [goods] by week [deadline()]","Block Hale at the fort and on land",need])
    rows

  -> tell(text)
    @message = text
    @log.push("Week [@week]   [text]")
    @log.shift if @log.size > 12

  -> act(id,i)
    return false if @outcome != "" || i < 0 || i >= @grid.count
    if @packing
      if id == "depart"
        return false if weight() > 100
        @packing = false
        @specialist = @leader == 2
        if @gear[5]
          @ore += 4
          @tools += 3
        reveal(@wagon,@gear[3] ? 4 : 3)
        plan()
        tell("[name()] reaches the Platte. Choose a town site.")
      elsif id == "lead"
        return false if !@roster.include?(i)
        choose(i)
      elsif id == "gear"
        return false if i >= @gear.size
        @gear[i] = !@gear[i]
      else
        return false
    elsif id == "next"
      advance()
    else
      return false if @orders <= 0
      list = options(i)+trade_options()+freight_options()
      choice = list.detect ->(row) row[0] == id
      return false if choice == nil || choice[3] != ""
      @orders -= 1
      order(id,i)
    @revision += 1
    @history.push([id,i])
    if @shipped >= 8 && @people >= 9 && @outcome == ""
      @outcome = "Charter won"
      tell("Fort Kearny signs with Cottonwood.")
    true

  -> order(id,i)
    case id
    when "link0","link1"
      line = @lines[id == "link0" ? 0 : 1]
      line.connect(line_path(line))
      line.path.each ->(cell) reveal(cell,1)
      @wood -= 4
      @cash -= 5
      tell("[line.name] connected. Assign a family in Routes.")
    when "crew0","crew1"
      line = @lines[id == "crew0" ? 0 : 1]
      line.crew = !line.crew
      tell(line.crew ? "Freight service to [line.name] started." : "Paused. Any cargo in transit will still arrive.")
    when "keep0","keep1"
      line = @lines[id == "keep0" ? 0 : 1]
      line.protect = !line.protect
      tell("Reserve for [line.name] set to [line.reserve] [line.goods].")
    when "move"
      @last_path = [@wagon]+@routes.path(i)
      @wagon = i
      @last_path.each ->(j) reveal(j,@gear[3] ? 3 : 2)
      plan()
      if i == @valley.fort
        @market = true
        tell("Freight route open. Trade from anywhere.")
      else
        tell("Wagon reached [tile(i)].")
    when "found"
      if !@towns.empty?
        @wood -= 8
        @cash -= 6
      @towns.push(i)
      @plots[i] = "Town"
      reveal(i,2)
      tell("[tile(i)] founded. Work within two hexes.")
    when "hire"
      @food -= 6
      @cash -= 4
      @people += 1
      tell("A family joins [tile(i)].")
    when "road"
      @wood -= 6
      @cash -= 8
      @road = [i]+freight_path(i)
      @road.each ->(j) reveal(j,1)
      tell("Road open. Assign a teamster at Cottonwood.")
    when "team"
      @team = !@team
      tell(@team ? "The teamster ships one lot whenever ready." : "A family returns from the freight road.")
    when "work"
      @staff[i] = !@staff[i]
      tell(@staff[i] ? "A family starts work." : "A family is free for other work.")
    when "remove"
      @wood += plot_cost(@plots[i]) / 2
      @plots[i] = ""
      @staff[i] = false
      tell("Plot cleared.")
    when "buy","boards"
      @food += 8 if id == "buy"
      @wood += 5 if id == "boards"
      @cash -= id == "buy" ? 5 : 6
      tell("Supplies arrived from Fort Kearny.")
    when "bid"
      r = request()
      @food -= r[1] if r[0] == 0
      @wood -= r[1] if r[0] == 1
      @ore -= r[1] if r[0] == 2
      @reserved = deadline()
      tell("Hale is locked out of the fort through week [@reserved].")
    when "sell0","sell1","sell2","ship"
      k = ["sell0","sell1","sell2","ship"].index(id)
      @food -= 6 if k == 0
      @wood -= 4 if k == 1
      @ore -= 3 if k == 2
      if k == 3
        @tools -= 3
        @shipped += 1
      @cash += price(k)
      tell("Sold [sale(k)] for $[price(k)] at the fort.")
      @prices[k] = [2,@prices[k]-2].max
    when "gather"
      @harvested.push(i)
      kind = @valley.land[i]
      if kind == "Pines"
        @wood += 5
      elsif kind == "Bluff"
        @ore += 3
      else
        @food += 5
      tell("The crew gathered supplies.")
    when "host","meal","iron","smith","repair","strip"
      encounter(id,i)
    else
      @plots[i] = id
      @wood -= plot_cost(id)
      @staff[i] = true if job(id) && workers() < @people
      tell("[id] built."+ (job(id) && !@staff[i] ? " Assign a family to start work." : ""))

  -> encounter(id,i)
    @visited.push(i)
    case id
    when "host","meal"
      @contacts.push("Ada")
      if id == "host"
        @tools += 2
        @cash += 12
        tell("Ada trades tools and $12 for hot coffee.")
      else
        @food += 9
        tell("Ada shares 9 grain from her wagon.")
    when "iron","smith"
      @contacts.push("Mara")
      if id == "smith"
        @cash -= 6
        @specialist = true
        tell("Mara adds a tool each week the forge runs.")
      else
        @ore += 5
        tell("Mara leaves 5 ore at camp.")
    else
      @contacts.push("Eli")
      if id == "strip"
        @wood += 6
        tell("Eli salvages 6 timber from the wagon.")
      elsif @valley.roll(1,41) < (@gear[0] ? 95 : 45)
        @cash += 14
        tell("Eli rolls on. His repair pays $14.")
      else
        tell("The axle splits. Eli continues on foot.")

  -> advance
    # Resolve exactly the plan shown after the player's final order.
    # Querying a map label before advancing must never affect the AI.
    best = @week == deadline() ? claim() : -1
    destination = @hale.destination(self)
    delta = forecast()
    @food += delta[0]
    @wood += delta[1]
    @ore += delta[2]
    @tools += delta[3]
    @flour += delta[5]
    @cash += delta[6]
    tell("Baked [delta[8]] flour to feed the town.") if delta[8] > 0
    @lines.each_with_index ->(line,k)
      if line.due == @week
        tell("[line.name] paid $[line.invoice] and [line.quantity] "+(k == 0 ? "timber." : "ore."))
      if delta[7][k] != nil
        tell("[line.lot] [line.goods] sent to [line.partner].")
      line.advance(@week,delta[7][k],price(0)-@prices[0])
    status = delta[4] > 0 ? "Forge idle. Supply 2 timber and 1 ore." : "Week [@week] complete. The stores are counted."
    status = "The forge produced [delta[3]] tool"+(delta[3] == 1 ? "." : "s.") if delta[3] > 0 && delta[4] == 0
    if @team && @tools >= 3
      @tools -= 3
      @shipped += 1
      @cash += 6
      @prices[3] = [2,@prices[3]-2].max
      status = "Teamster delivered 3 tools for $6."
    if @food < 0
      @food = 0
      @people -= 1
      status = "Short of grain. A family has left."
      if workers() > @people
        if @team
          @team = false
        elsif @lines.any?(->(line) line.crew)
          driver = @lines.detect ->(line) line.crew
          driver.crew = false
        else
          @staff[@staff.index(true)] = false
    @weeks.push([@people,@shipped,@cash,@food])
    if @people >= 9 && @shipped >= 8
      @outcome = "Charter won"
      tell("The last wagon reached Fort Kearny in time.")
      return
    4.times ->(k)
      base = [4,5,5,7][k]
      @prices[k] += 1 if @prices[k] < base
    if @week == deadline()
      classic = @week <= @classic
      if classic
        if @reserved != @week
          @prices[3] = [2,@prices[3]-2].max
          @competition += 1
      elsif @hale.trade(self,destination)
        status = @hale.last if @food > 0
        @competition += 1 if @reserved != @week
      if best >= 0 && (classic || @hale.buy_land)
        @ranch.push(best)
        @known[best] = true
        plan()
    @hale.produce(self)
    if @people == 0 || @week == 40
      @outcome = @people == 0 ? "Trail abandoned" : "Charter lost"
      tell(@people == 0 ? "No families remain in the valley." : "Hale Freight secured the winter charter.")
      @orders = 0
      return
    @week += 1
    @orders = 3
    tell(status)

  # A save is a bounded command stream. Rebuild into a fresh company
  # before replacing any live state, validating every order on the way.
  -> encode
    rows = ["Platte 2 [@valley.seed] [@classic] "+@roster.join(" ")]
    @history.each ->(a) rows.push("[a[0]]|[a[1]]")
    rows.join("\n")

  -> .restore(text)
    raise "Invalid journal" if text.empty? || text.size > 131072
    lines = text.split("\n")
    header = lines.shift.split(" ")
    raise "Unknown journal" if header.size < 4 || header[0] != "Platte" || !["1","2"].include?(header[1])
    # Replay version-one land decisions only up to the point of import.
    if header[1] == "1"
      classic = lines.count ->(line) line.split("|")[0] == "next"
      classic = 0 if classic < 8
    else
      word = header.delete_at(3)
      classic = word.to_i
      raise "Bad migration" if classic.to_s != word || classic < 0 || classic > 40
    raise "Invalid roster" if header.size < 4 || header.size > 7
    raise "Invalid valley" if header[2].to_i.to_s != header[2] || header[3] != "0"
    roster = [0]
    (header.size-4).times ->(k)
      s = header[k+4]
      raise "Invalid traveler" if !["1","2","3"].include?(s) || s.to_i <= roster[k]
      roster.push(s.to_i)
    game = Company.new(header[2].to_i,roster,classic)
    lines.each ->(line)
      parts = line.split("|")
      raise "Invalid order" if parts.size != 2 || parts[1].to_i.to_s != parts[1] || !game.act(parts[0],parts[1].to_i)
    game
