in Tidelight

# Draw the same terrain and mission markers the player will encounter.
# The atlas uses the starting charts, independent of play and editor state.
+ Atlas
  rw :chapter

  -> new(@session,@ui)
    @chapter = 0
    @gold = 0xffce70ff
    @aqua = 0x80e3d3ff
    @white = 0xfff4dcff
    @ink = 0x082635ff
    @brief = [
      ["Light two towers. The second", "prism lies in the western ruins."],
      ["Cut through groves for timber", "and link the outer islands."],
      ["Four dark towers. Find a route", "home through the broken coast."],
      ["Two crews await rescue across", "the flats. Bring one home at a time."],
      ["Find the stranded sailors and", "restore both guiding lights."],
      ["Three signals in the mist. Sweep", "the coast before the storm hits."]]
    @colors = {"g": 0x9abb77ff,"f": 0x437859ff,"^": 0xb8beb2ff,"~": 0x61bcb5ff,"s": 0xeeba6dff,"H": 0xffdb8eff,"P": 0x55cabaff,"B": 0xffcf70ff,"R": 0xf96447ff,"M": 0xf986ccff}

  -> command
    x = (@ui.w-934)/2
    y = (@ui.h-574)/2
    @ui.box(0,0,@ui.w,@ui.h,0x011622bc)
    @ui.panel(x,y,934,574)
    @ui.cap(x+30,y+25,"T I D E L I G H T",@gold)
    @ui.text(x+28,y+48,"Expeditions",29,@white,2)
    action = ""
    ["Keepers","Rescue","Strait","Market","Bell","Saltglass","Breakers","Sunbreak","Lagoon","Crown"].each_with_index ->(name,i)
      @chapter = i if @ui.button(x+175+63*i,y+37,60,42,name,@chapter == i,13)
    action = "atlas" if @ui.button(x+806,y+37,98,42,"Close")
    return feature(x,y,action,@chapter+4) if @chapter >= 2
    3.times ->(i)
      pick = entry(x+30+i*295,y+109,i+@chapter*3)
      action = pick if pick != ""
    @ui.box(x+30,y+511,874,1,0x44626aff)
    if @chapter == 0
      @ui.text(x+30,y+531,"Visit every beacon, then return to the harbor. Each extra light needs a prism from the ruins.",18,@white)
    else
      @ui.text(x+30,y+531,"Sandbars open on odd days. Bridge them at high tide or wait. Survey locates a distant rescue camp.",18,@white)
    action

  -> entry(x,y,index)
    island = @session.atlas[index]
    best = @session.records[index]
    @ui.box(x,y,284,381,0x143745ff)
    @ui.box(x,y,284,156,0x0a4658ff)
    5.times ->(j)
      @ui.line(x+12,y+17+30*j,x+272,y+17+30*j,1,0x76d0d523)
    9.times ->(j)
      @ui.line(x+22+30*j,y+7,x+22+30*j,y+149,1,0x76d0d523)
    miniature(island.grid,x+142,y+78)
    @ui.box(x,y,284,2,best == nil ? 0x729295ff : @gold)
    @ui.text(x+16,y+169,@session.names[index],27,@white,2)
    @ui.cap(x+16,y+208,"0[index+1]    /    [island.days] DAYS",@gold)
    @brief[index].each_with_index ->(line,j)
      @ui.text(x+16,y+234+22*j,line,17,@white)
    if best != nil
      @ui.text(x+16,y+297,"Best    Day [best.day]   /   [best.ap] AP left",17,@aqua,1)
      return "watch[index]" if @ui.button(x+152,y+329,116,36,"Replay")
    else
      @ui.text(x+16,y+297,"No crossing recorded",17,0x96b9bdff)
    return "map[index]" if @ui.button(x+16,y+329,best == nil ? 252 : 128,36,"Set sail",true)
    ""

  -> feature(x,y,action,index)
    island = @session.atlas[index]
    best = @session.records[index]
    market = index == 7
    bell = index == 8
    salt = index == 9
    breakers = index == 10
    sunbreak = index == 11
    lagoon = index == 12
    crown = index == 13
    @ui.box(x+30,y+109,480,435,0x0a4658ff)
    10.times ->(j)
      @ui.line(x+36,y+142+40*j,x+504,y+142+40*j,1,0x76d0d52a)
    11.times ->(j)
      @ui.line(x+70+40*j,y+116,x+70+40*j,y+510,1,0x76d0d52a)
    miniature(island.grid,x+270,y+316,salt || sunbreak || lagoon || crown ? 19 : (market || bell || breakers ? 20 : 5))
    @ui.box(x+30,y+109,480,2,@gold)
    number = index < 9 ? "0[index+1]" : (index+1).to_s
    @ui.cap(x+45,y+124,"[number]   /   [island.grid.width] x [island.grid.depth]",@aqua)
    @ui.cap(x+469,y+124,"N",@white)
    @ui.line(x+475,y+145,x+475,y+171,2,@white)
    @ui.diamond(x+475,y+151,6,@white)
    @ui.box(x+30,y+500,480,44,0x133744ff)
    @ui.box(x+64,y+518,7,7,@white)
    @ui.text(x+85,y+512,"Harbor",17,@white)
    @ui.diamond(x+216,y+522,5,@gold)
    @ui.text(x+232,y+512,"Beacon",17,@white)
    @ui.disk(x+360,y+522,6,0xff603fff)
    @ui.disk(x+360,y+522,~2.5,@white)
    @ui.text(x+376,y+512,"Rescue",17,@white)
    a = x+542
    label = market ? "AFTER DARK" : "LONG VOYAGE"
    label = "TIDAL PASSAGES" if bell
    label = "TWIN CROSSINGS" if salt
    label = "THE OUTER REEF" if breakers
    label = "THE HIGH PASS" if sunbreak
    label = "THE LAGOON" if lagoon
    label = "THE BALLOON RACE" if crown
    @ui.cap(a,y+122,"[label]    /    [island.days] DAYS",@gold)
    @ui.text(a-2,y+154,@session.names[index],42,@white,2)
    goals = market ? "3 beacons    /    1 stranded crew" : "4 beacons    /    2 stranded crews"
    goals = "3 beacons    /    1 stranded crew" if lagoon
    goals = "2 beacons    /    2 stranded crews" if salt
    goals = "3 beacons    /    2 stranded crews" if sunbreak
    @ui.text(a,y+215,(bell || breakers || crown) ? "2 beacons    /    1 stranded crew" : goals,19,@aqua,1)
    lines = ["Two passages lead out of the harbor.",
             "Each circles a pair of dark towers and",
             "a rescue camp. Bring one crew home",
             "before tackling the other passage.",
             "",
             "Cut timber to bridge the channels.",
             "Save a day by crossing at low tide."]
    if crown
      lines = ["Light the west tower and cross back",
               "before the flats flood on day three.",
               "",
               "Bridge the shoal to the north camp.",
               "Escort the crew home and trade for",
               "a prism. The east flats open again",
               "at dawn on day six."]
    elsif lagoon
      lines = ["Cross the west flats by lantern light.",
               "Escort the crew home before day three.",
               "",
               "Trade for a prism at the harbor.",
               "Bridge the shoal below the north light.",
               "The eastern flats open on day five.",
               "Find the last prism beyond the flats."]
    elsif sunbreak
      lines = ["Bring the western crew home before",
               "the flats flood on day three.",
               "",
               "Trade at the market for a prism.",
               "Cut timber to bridge the two shoals.",
               "Find the other crew and follow the",
               "pass to the ruins above the mill."]
    elsif breakers
      lines = ["Three days of high water will cut",
               "the harbor off from both towers.",
               "Cross the north flats on day one.",
               "",
               "Bridge the shoal beyond the grove.",
               "Bring the crew home by the southern",
               "reef when the tide falls on day five."]
    elsif salt
      lines = ["The flats open on days 2-3 and 6-7.",
               "Bring one crew home on each tide.",
               "Light the towers along the way.",
               "",
               "Find a second prism in the northern",
               "ruins. Save timber for the shoal.",
               "Survey first to locate the crews."]
    elsif bell
      lines = ["The bells mark two shallow crossings.",
               "Reach the western light before the",
               "tide turns. Find a second prism.",
               "",
               "A crew waits on the eastern shore.",
               "Press P to plot a course, then Enter",
               "to confirm one leg at a time."]
    elsif market
      lines = ["No ruins remain in this harbor.",
               "Stand beside a pink market stall.",
               "Click it to trade one timber and",
               "one action for its only prism.",
               "",
               "Keep wood for the eastern crossing.",
               "The western flats flood on even days."]
    lines.each_with_index ->(line,i)
      @ui.text(a,y+255+23*i,line,18,@white)
    @ui.box(a,y+437,356,1,0x44626aff)
    if best != nil
      @ui.text(a,y+455,"Best    Day [best.day]   /   [best.ap] AP left",18,@aqua,1)
      return "watch[index]" if @ui.button(a+182,y+495,174,44,"Replay")
    else
      @ui.text(a,y+455,"No crossing recorded",18,0x96b9bdff)
    return "map[index]" if @ui.button(a,y+495,best == nil ? 356 : 174,44,"Set sail",true)
    action

  -> miniature(grid,cx,cy,size = 0)
    size = 152 / grid.depth if size == 0
    left = cx - grid.width * size / 2
    top = cy - grid.depth * size / 2
    markers = []
    i = 0
    while i < grid.count
      tile = grid.tiles[i]
      if tile != "."
        x = left + i % grid.width * size
        y = top + i / grid.width * size
        @ui.box(x-2,y-2,size+4,size+4,0x22858aff)
      i += 1
    i = 0
    while i < grid.count
      tile = grid.tiles[i]
      if tile != "."
        x = left + i % grid.width * size
        y = top + i / grid.width * size
        @ui.box(x,y,size,size,@colors[tile])
        markers.push(i) if "BRH".include?(tile)
      i += 1
    markers.each ->(n)
      a = left + n % grid.width * size + size / 2
      b = top + n / grid.width * size + size / 2
      @ui.disk(a,b,8,@ink)
      if grid.tiles[n] == "B"
        @ui.diamond(a,b,5,@gold)
      elsif grid.tiles[n] == "R"
        @ui.disk(a,b,6,0xff603fff)
        @ui.disk(a,b,~2.5,@white)
      else
        @ui.box(a-3,b-3,7,7,@white)
