use illustration
in Platte

+ Ledger
  ro :side, :command, :hover
  -> new(@ui)
    @print = Printer.new(@ui)
    @ink = 0x192f30ff
    @deep = 0x122828ff
    @light = 0xfff4d7ff
    @green = 0x216555ff
    @brass = 0xf4be64ff
    @paper = 0xf6e8caff
    @detail = 0x615a46ff
    @rule = 0xd1b98fff
    @red = 0x9a432bff
    size()

  -> size
    @side = @ui.w < 1190 ? 326 : 362
    @edge = @ui.w-@side
    @x = @edge+22
    @width = @side-44
    @h = @ui.h
    @compact = @h < 803
    @step = @compact ? 49 : 60

  -> label(x,y,text,color)
    @ui.text(x,y,text,13,color,1,1)

  -> fit(x,y,text,size,c,font = 0)
    while size > 12 && @ui.measure(text,size,font) > @width
      size -= 1
    @ui.text(x,y,text,size,c,font)

  -> paragraph(x,y,text,n)
    line = ""
    text.split(" ").each ->(word)
      words = line == "" ? word : line+" "+word
      if @ui.measure(words,n) > @width
        @ui.text(x,y,line,n,@detail)
        line = word
        y += n+4
      else
        line = words
    @ui.text(x,y,line,n,@detail)
    y+n+4

  -> press(x,y,w,h,id,n = 0)
    hot = @ui.inside(x,y,w,h)
    @command = [id,n] if hot && @ui.click
    hot

  -> button(x,y,w,h,name,id,emphasis = false)
    over = press(x,y,w,h,id)
    fill = emphasis ? @green : @ink
    @ui.box(x,y,w,h,over ? 0x357963ff : fill)
    @ui.centered(x+w / 2,y+(h-16) / 2,name,16,@light,1)

  -> header
    @ui.box(0,0,@ui.w,72,@deep)
    @ui.box(0,71,@ui.w,2,0xb88849ff)
    @print.seal(38,35)
    @ui.text(73,11,"Trail & Error",29,@light,2)
    @ui.text(75,46,"PLATTE VALLEY",12,@brass,1,2)
    start = @ui.w < 1190 ? 244 : 283
    space = (@ui.w-start-8) / 7
    delta = @g.forecast
    shipping = @g.delivery?
    change = [delta[0],delta[1],delta[2],delta[3]-(shipping ? 3 : 0),delta[5],delta[6]+(shipping ? 6 : 0)]
    values = [@g.food,@g.wood,@g.ore,@g.tools,@g.flour,@g.cash,"[@g.people] / [@g.beds]"]
    values[6] = @g.people if @g.packing || @g.beds == 0
    ["GRAIN","TIMBER","ORE","TOOLS","FLOUR","DOLLARS","FAMILIES"].each_with_index ->(name,i)
      x = start+space*i
      @ui.box(x-9,18,1,35,0x35514cff)
      @print.icon([0,1,2,3,6,4,5][i],x+12,36)
      label(x+34,14,name,0xd0c3a5ff)
      size = space < 125 ? 20 : 24
      @ui.text(x+34,32,values[i].to_s,size,@light,1)
      if i < 6 && !@g.packing && @g.outcome == "" && change[i] != 0
        px = x+39+@ui.measure(values[i].to_s,size,1)
        @ui.text(px,38,(change[i] > 0 ? "+" : "")+change[i].to_s,15,change[i] > 0 ? 0x92dcb3ff : 0xffaf78ff,1)

  -> top
    y = 94
    w = @edge < 820 ? 183 : 209
    @ui.box(20,y,w,58,0x102322ed)
    @ui.box(20,y,3,58,@brass)
    @ui.text(35,y+8,"[@g.date] 1849",21,@light,2)
    @ui.text(36,y+34,"Week [@g.week] / 40    [@g.weather]",15,0xdccbacff,1)
    @ui.box(20,y+64,w,36,0x102322ed)
    backend = @board.metal ? "Metal" : "GL"
    @ui.text(35,y+74,"[@g.surveyed] / [@g.grid.count] surveyed   [backend]",15,@light)
    # A rotating north needle also resets the camera to the wagon.
    cx = @edge-51
    cy = 126
    over = press(cx-28,cy-28,56,56,"center")
    @ui.disk(cx,cy,29,over ? @brass : 0xd2b578ff)
    @ui.disk(cx,cy,27,0x192e2def)
    a = @board.camera.yaw
    dx = Math.sin(a)
    dy = -Math.cos(a)*Math.sin(@board.camera.pitch)
    scale = ~1.0 / Math.hypot(dx,dy)
    dx *= scale
    dy *= scale
    @ui.triangle(cx-6*dy,cy+6*dx,cx+6*dy,cy-6*dx,cx+14*dx,cy+14*dy,@brass)
    @ui.triangle(cx-6*dy,cy+6*dx,cx+6*dy,cy-6*dx,cx-14*dx,cy-14*dy,0x85a09aff)
    @ui.centered(cx+dx*20,cy+dy*20-6,"N",12,@light,1)

  -> ring(i,color,thick)
    cam = @board.camera
    grid = @g.grid
    x = grid.xs[i]
    z = grid.zs[i]
    y = @g.valley.height[i]
    6.times ->(j)
      a = grid.corners[j]
      b = grid.corners[(j+1)%6]
      ax = x+a[0]*~0.962
      az = z+a[1]*~0.962
      bx = x+b[0]*~0.962
      bz = z+b[1]*~0.962
      @ui.line(cam.project_x(ax,az),cam.project_y(ax,y,az),cam.project_x(bx,bz),cam.project_y(bx,y,bz),thick,color)

  -> marker(i,title,c,h)
    cam = @board.camera
    g = @g.grid
    x = cam.project_x(g.xs[i],g.zs[i]).round
    base = cam.project_y(g.xs[i],@g.valley.height[i],g.zs[i])
    y = (base-h*cam.height / cam.span).round
    w = @ui.measure(title,15,1)+24
    return if x < 25 || x > @edge-25 || y < 102 || y > @h-100
    x = [[x,w / 2+6].max,@edge-w / 2-6].min
    y = 220 if y < 220 && x-w / 2 < 231 && base > 219
    # Resolve labels in priority order. Keep the pointer tied to the
    # same hex even when a rotated view stacks two names together.
    anchor = y
    placed = false
    while !placed
      return if y < 102 || (y < 220 && x-w / 2 < 231) || (y < 176 && x+w / 2 > @edge-92)
      placed = true
      @labels.each ->(other)
        if (other[0]-x).abs*2 < other[2]+w+8 && (other[1]-y).abs < 36
          y = other[1]-36
          placed = false
    @labels.push([x,y,w])
    @ui.line(x,y+13,x,anchor+14,2,c) if y != anchor
    @ui.box(x-w / 2,y-14,w,26,0x0a191cc9)
    @ui.box(x-w / 2,y-16,w,26,c)
    @ui.box(x-w / 2,y-16,w,2,@brass)
    @ui.triangle(x-6,y+10,x+6,y+10,x,y+17,c)
    @ui.centered(x,y-10,title,15,@light,1)
    @command = ["select",i] if @ui.click && @ui.inside(x-w / 2,y-16,w,32) && !@g.packing

  -> route(to)
    return if @g.routes.distance[to] < 1
    cam = @board.camera
    g = @g.grid
    prior = @g.wagon
    @g.routes.path(to).each ->(i)
      u = cam.project_x(g.xs[prior],g.zs[prior])
      v = cam.project_y(g.xs[prior],@g.valley.height[prior],g.zs[prior])
      x = cam.project_x(g.xs[i],g.zs[i])
      y = cam.project_y(g.xs[i],@g.valley.height[i],g.zs[i])
      7.times ->(j)
        a = u+(x-u)*j / ~7.0
        b = v+(y-v)*j / ~7.0
        @ui.disk(a,b,4,0x393620bb)
        @ui.disk(a,b,~2.4,@light)
      prior = i

  # The same paths drive deck construction, the freight wagons and
  # this annotated view. Each arrow points toward its regional buyer.
  -> freight_path(line,k)
    cam = @board.camera
    grid = @g.grid
    ink = k == 0 ? 0x863c12ff : 0x0e4b53ff
    tint = k == 0 ? 0xffcb6cff : 0x71ebddff
    tint = 0xd7cfbaff if !line.crew
    line.path.each_with_index ->(i,j)
      next if j == 0
      prior = line.path[j-1]
      x = cam.project_x(grid.xs[prior],grid.zs[prior])
      y = cam.project_y(grid.xs[prior],@board.deck(prior),grid.zs[prior])
      dx = cam.project_x(grid.xs[i],grid.zs[i])-x
      dy = cam.project_y(grid.xs[i],@board.deck(i),grid.zs[i])-y
      len = Math.hypot(dx,dy)
      next if len < 8
      u = dx / len
      v = dy / len
      x += dx*~0.5
      y += dy*~0.5
      a = [~0.34*len,~28.0].min
      @ui.line(x-u*a,y-v*a,x+u*a,y+v*a,5,ink)
      @ui.line(x-u*a,y-v*a,x+u*a,y+v*a,~2.5,tint)
      @ui.disk(x,y,8,ink)
      @ui.triangle(x+5*u,y+5*v,x-3*u-5*v,y-3*v+5*u,x-3*u+5*v,y-3*v-5*u,tint)

  -> overlay
    @hover = -1
    if @ui.inside(0,73,@edge,@h-166) && !@g.packing
      @hover = @board.pick(@ui.mx,@ui.my)
      @command = ["select",@hover] if @ui.click && @hover >= 0
    focus = @hover >= 0 ? @hover : @selected
    if @freight_page
      @g.lines.each_with_index ->(line,k) freight_path(line,k)
    elsif focus != @g.wagon && !@g.packing
      route(focus)
    @g.ranch.each ->(i) ring(i,0xf5956277,2)
    target = @g.claim
    ring(target,0xeb6427ff,3) if target >= 0
    ring(@selected,0x302a1ecc,6)
    ring(@selected,0xffdb75ff,~3.4)
    ring(@hover,0xfff1d5ff,2) if @hover >= 0 && @hover != @selected
    @labels = []
    named = @g.towns.include?(@g.wagon) || @g.wagon == @g.valley.fort
    marker(@g.wagon,named ? "[@g.tile(@g.wagon)]  /  Wagon" : "Your wagon",@green,~0.93)
    marker(@g.valley.fort,"Fort Kearny",0x23455aff,~1.03) if @g.wagon != @g.valley.fort
    marker(@g.valley.rival,"Hale Freight",0x823721ff,~1.04)
    marker(target,"Hale  /  Wk [@g.deadline]",@red,~0.72) if target >= 0
    @g.lines.each_with_index ->(line,k)
      marker(line.cell,line.name,k == 0 ? 0x863c12ff : 0x0e4b53ff,~1.04) if !line.path.empty? && line.cell != @g.wagon && !@g.towns.include?(line.cell)
    @g.towns.each ->(i) marker(i,@g.tile(i),@green,~1.04) if i != @g.wagon
    @g.valley.sites.keys.each ->(i)
      if @g.known[i] && !@g.visited.include?(i) && i != @g.wagon
        marker(i,"?",0x8c5325ff,~0.91)
    top()
    bx = 20
    by = @h-88
    w = @edge-40
    @ui.box(bx,by,w,68,0x112626ef)
    @ui.box(bx,by,4,68,@brass)
    status = @notice != "" ? @notice : @g.message
    @ui.text(bx+19,by+10,status,18,@light,1)
    sub = @hover >= 0 ? @g.tile(@hover)+"    /    " : ""
    tip = @g.packing ? "Same valley, different gear. Change the cargo to open new choices." : @g.hint
    tip = "Keep one load in town. Spare flour feeds hungry families." if @freight_page
    tip = "Repack to try a different path through this valley." if @g.outcome != ""
    size = @edge < 780 ? 14 : 16
    sub = "" if @ui.measure(sub+tip,size) > @edge-228
    @ui.text(bx+19,by+37,sub+tip,size,0xe0c797ff)
    button(@edge-176,by+14,42,40,"-","out")
    button(@edge-128,by+14,42,40,"+","in")
    button(@edge-80,by+14,44,40,"?","help")

  -> packing
    y = @h-150
    @ui.box(20,y,513,52,@deep)
    if @g.roster.size > 1
      button(26,y+6,178,40,"Play as [@g.name]    P","lead",true)
      @ui.text(217,y+17,@g.perk,15,@light)
    else
      button(26,y+6,198,40,"Crossroads    /    C","crossroads",true)
      button(232,y+6,141,40,"Week 7    T","town")
      @ui.text(385,y+17,"DEMO TOWNS",13,@brass,1,1)
    h = @compact ? 84 : 119
    @print.hills(@edge,73,@side,h)
    y = 73+h+15
    @ui.text(@x,y,"Pack the wagon",29,@ink,2)
    total = @g.weight
    @ui.text(@x,y+39,"[@g.valley.seed]   /   VALLEY SEED",13,@detail,1,1)
    @ui.text(@edge+@side-137,y+36,"[total] / 100 lb",17,total > 100 ? @red : @green,1)
    @ui.box(@x,y+61,@width,5,@rule)
    @ui.box(@x,y+61,@width*[100,total].min / 100,5,total > 100 ? @red : @green)
    y += 78
    @g.supplies.each_with_index ->(s,k)
      active = @g.gear[k]
      over = press(@x-5,y,@width+10,@step,"gear",k)
      @ui.box(@x-5,y,@width+10,@step-1,0xead8b3ff) if over
      @ui.box(@x,y+11,19,19,active ? @green : @rule)
      if active
        @ui.line(@x+4,y+20,@x+8,y+24,~2.3,@light)
        @ui.line(@x+8,y+24,@x+16,y+15,~2.3,@light)
      else
        @ui.box(@x+2,y+13,15,15,@paper)
      @ui.text(@x+31,y+5,s[0],18,@ink,1)
      @ui.text(@x+31,y+26,s[2],15,@detail)
      @ui.text(@x+@width-52,y+7,"[s[1]] lb",16,@green,1)
      y += @step
      @ui.box(@x,y-1,@width,1,@rule)
    if @h-y >= 195
      paragraph(@x,y+13,"Win the winter charter with 9 families and 8 shipments of tools by week 40.",17)
    if total > 100
      @ui.box(@x,@h-74,@width,49,@red)
      @ui.centered(@x+@width / 2,@h-59,"Unload [total-100] lb to depart",17,@light,1)
    else
      button(@x,@h-74,@width,49,"Set out    /    Enter","depart",true)
    if @h-y >= 127
      button(@x,@h-119,@width / 2-4,35,"New valley","new")
      button(@x+@width / 2+4,@h-119,@width / 2-4,35,"Load save","load")

  -> option(row,i,y)
    locked = row[3] != "" || @g.orders == 0
    hot = !locked && press(@x,y,@width,@step-6,"action",i)
    @ui.box(@x,y,@width,@step-6,locked ? 0xe2d4b5ff : (hot ? 0x307862ff : @ink))
    @ui.box(@x,y,4,@step-6,locked ? @rule : @brass)
    @ui.text(@x+15,y+4,row[1],18,locked ? @detail : @light,1)
    detail = row[3] == "" ? row[2] : row[3]
    @ui.text(@x+15,y+(@compact ? 24 : 27),detail,15,locked ? @detail : 0xd3ccc0ff)
    @ui.text(@x+@width-24,y+11,(i+1).to_s,16,locked ? @detail : @brass,3)

  -> land_note(i)
    plot = @g.plots[i]
    v = @g.valley
    if i == @g.claim
      return "Hale plans to claim this land in week [@g.deadline]. Place a bid at the Market to stop them."
    if !@g.known[i]
      return "Scout the ground to reveal resources and meet other travelers."
    if i == v.fort
      return @g.market ? "Freight route open. The fort pays $[@g.price(3)] per crate of three tools." : "Bring the wagon here once to unlock trade from any settlement."
    if @g.ranch.include?(i)
      return "Hale claims new ground and ships tools every fourth week, starting in week 8."
    if v.sites.has_key?(i) && !@g.visited.include?(i)
      if @g.wagon != i
        return "A traveler waits here. Bring the wagon to hear their story."
      case v.sites[i]
      when "Axle"
        return "Eli broke a wheel on the bluff. A saw improves the repair odds."
      when "Smith"
        return "Mara can increase forge output or spare some ore for your crew."
      else
        return "Ada misses her morning coffee. She has tools to spare."
    if plot == "Town"
      return "Freight road active. A family ships 3 tools for $6 at the end of each week." if @g.team && i == @g.towns[0]
      return "[@g.people] of [@g.beds] beds filled. Build on plots up to two hexes away."
    if plot != ""
      note = @g.job(plot) ? (@g.staff[i] ? "Staffed. " : "Idle. ") : ""
      return note+@g.yield_text(plot,i)+"."
    if v.land[i] == "River"
      return @g.gear[2] ? "Your rope cuts the river crossing cost from 3 to 1." : "Crossing costs 3 movement. Pack rope next time to reduce it to 1."
    if !@g.local?(i)
      return "Found a town here or scout farther. River farms grow an extra grain." if i == @g.wagon && v.land[i] == "Prairie"
      return v.land[i] == "Prairie" ? "Move the wagon onto this meadow to found a settlement." : "Gather supplies here or settle within two hexes to work this land."
    if v.land[i] == "Pines"
      return "A logging camp produces [@g.lumber] timber each week."
    if v.land[i] == "Bluff"
      return "Each iron pit produces 2 ore a week. Bluffs cost 2 movement."
    "Farm +[@g.grain(i)] grain. A mill grinds surplus grain into flour. A forge makes tools."

  -> land
    i = @selected
    @ui.text(@x,141,@g.tile(i),30,@ink,2)
    label(@x,184,i == @g.wagon ? "WAGON HERE" : (@g.local?(i) ? "IN TOWN REACH" : "OPEN COUNTRY"),@green)
    paragraph(@x,211,land_note(i),17)
    y = @compact ? 282 : 300
    @options.each_with_index ->(row,k)
      option(row,k,y)
      y += @step
    if y+93 < @h-145
      label(@x,y+20,"THIS WEEK",@green)
      delta = @g.forecast
      fit(@x,y+44,"[@g.people] grain eaten   /   [delta[0]+@g.people] after milling",17,@ink)
      fit(@x,y+68,"Tools forged  [delta[3]]   /   Forges short  [delta[4]]",17,delta[4] > 0 ? @red : @ink)

  -> market
    @ui.text(@x,141,"Fort Kearny",30,@ink,2)
    if @g.market
      if @options.size == 7
        option(@options[6],6,241-@step)
      elsif @g.reserved == @g.deadline
        paragraph(@x,187,"Your bid secured the fort. Hale cannot expand through week [@g.reserved].",17)
      else
        paragraph(@x,187,"Selling lowers prices. Wait a week for demand to recover.",17)
      6.times ->(k) option(@options[k],k,241+k*@step)
    else
      y = paragraph(@x,192,"Visit the trading post across the Platte with your wagon to open the freight route.",18)
      button(@x,y+26,@width,44,"Locate the fort","fort",true)
      paragraph(@x,y+98,"Once connected, send 3 tools to fill a contract. The fort also buys grain, timber and ore.",17)

  -> freight_button(k,x,y,w)
    row = @options[k]
    locked = row[3] != "" || @g.orders == 0
    hot = !locked && press(x,y,w,33,"action",k)
    @ui.box(x,y,w,33,locked ? 0xe2d4b5ff : (hot ? 0x368371ff : @ink))
    @ui.centered(x+w / 2,y+9,"[k+1]   [row[1]]",15,locked ? @detail : @light,1)

  -> freight
    y = 138
    height = @compact ? 151 : 188
    @g.lines.each_with_index ->(line,k)
      row = @options[k*2]
      ready = !line.path.empty?
      locate = press(@x,y,@width,26,"depot",k)
      tint = k == 0 ? 0x984716ff : 0x0d655eff
      @ui.disk(@x+7,y+12,6,tint)
      @ui.text(@x+22,y,line.name,24,locate ? tint : @ink,2)
      @ui.text(@x+@width-55,y+5,"Locate",14,@green,1)
      price = line.quote+@g.price(0)-@g.prices[0]
      product = k == 0 ? "timber" : "ore"
      fit(@x,y+31,"[line.lot] [line.goods]  for  $[price] + [line.quantity] [product]",17,tint,1)
      info = line.status(@g.week)
      info = row[3] if row[3] != "" && line.due == 0
      info = "Open for 4 timber and $5, then assign a family." if !ready && row[3] == ""
      fit(@x,y+54,info,16,@detail)
      if !@compact
        text = ready ? "[line.partner]   /   [line.path.size-1] hexes   /   Reserve [line.reserve] [line.goods]" : (k == 0 ? "A mill turns 3 grain into 2 flour." : "Imports feed the forge next week.")
        fit(@x,y+78,text,15,@detail)
      w = @width / 2-4
      freight_button(k*2,@x,y+height-70,w)
      freight_button(k*2+1,@x+w+8,y+height-70,w)
      @ui.box(@x,y+height-19,@width,1,@rule)
      y += height
    label(@x,y,"HALE FREIGHT   /   WEEK [@g.deadline]",@red)
    fit(@x,y+22,@g.hale.plan(@g),19,@ink,1)
    fit(@x,y+49,"$[@g.hale.cash]   /   [@g.hale.tools] tools   /   [@g.hale.wood] timber   /   [@g.hale.flour] flour",15,@detail)
    if y+136 < @h-143
      paragraph(@x,y+76,"Bidding at the fort protects your frontier. Hale can still sell to regional buyers.",16)

  -> journal
    @ui.text(@x,141,"Field journal",30,@ink,2)
    label(@x,184,"[@g.name]    /    SEED  [@g.valley.seed]",@green)
    y = paragraph(@x,214,"Win with 9 families and 8 tool shipments. Hale takes the charter at the end of week 40.",17)
    y = paragraph(@x,y+8,"Each family eats 1 grain a week. An empty pantry costs a family.",16)
    if @former != nil
      k = [@former.weeks.size,@g.weeks.size].min
      if k > 0
        a = @former.weeks[k-1]
        b = @g.weeks[k-1]
        y = paragraph(@x,y+8,"Week [k] vs last run   /   Families [b[0]] vs [a[0]], shipments [b[1]] vs [a[1]], cash $[b[2]] vs $[a[2]].",16)
      else
        y = paragraph(@x,y+8,"Last run, week [@former.week]   /   [@former.people] families, [@former.shipped] shipped.",16)
    if @g.contacts.size > 0 && y+68 < @h-242
      y = paragraph(@x,y+8,"Repack to play as "+@g.contacts.join(", ")+".",16)
    if @h-266-y >= 66
      label(@x,y+12,"RECENT ENTRIES",@green)
      y += 38
      @g.log.reverse.each ->(line)
        break if y+43 >= @h-251
        y = paragraph(@x,y,line,15)+6
    w = @width / 2-4
    button(@x,@h-242,w,38,"Save   F5","save")
    button(@x+w+8,@h-242,w,38,"Load   F9","load")
    button(@x,@h-195,w,38,"Repack","again")
    button(@x+w+8,@h-195,w,38,"New valley","new")

  -> play(page)
    @ui.box(@edge,73,@side,48,@ink)
    4.times ->(k)
      a = @edge+@side*k / 4
      b = @edge+@side*(k+1) / 4
      over = press(a,73,b-a,48,"tab",k)
      @ui.box(a,73,b-a,48,0x38544aff) if over
      @ui.centered((a+b) / 2,89,["Land","Market","Journal","Routes"][k],16,page == k ? @brass : @light,1)
      @ui.box(a,118,b-a,4,@brass) if page == k
    if @g.outcome != ""
      @ui.text(@x,160,@g.outcome,30,@ink,2)
      paragraph(@x,214,@g.message,18)
      paragraph(@x,299,"Week [@g.week]   /   [@g.people] families, [@g.shipped] shipments and $[@g.cash] in the bank.",17)
      button(@x,390,@width,49,"Repack the same valley","again",true)
      button(@x,451,@width,42,"Try a new valley","new")
      return
    if page == 0
      land()
    elsif page == 1
      market()
    elsif page == 3
      freight()
    else
      journal()
    @ui.box(@edge,@h-143,@side,143,0xead8b6ff)
    @ui.box(@edge,@h-143,@side,1,@rule)
    fit(@x,@h-130,"Charter   [@g.shipped] / 8 lots     [@g.people] / 9 families",17,@ink,1)
    fit(@x,@h-103,"Hale   [@g.competition] / 9     [@g.people-@g.workers] idle families",16,@detail)
    count = @g.orders == 1 ? "1 order" : "[@g.orders] orders"
    button(@x,@h-68,@width,47,"End week      [count] left","next",true)

  -> draw(@g,@board,@selected,page,@options,@notice,@former)
    @command = nil
    @freight_page = page == 3
    overlay()
    @ui.box(@edge-7,72,7,@h-72,0x07191e44)
    @ui.box(@edge,72,@side,@h-72,@paper)
    if @g.packing
      packing()
    else
      play(page)
    header()
