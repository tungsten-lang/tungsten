use ../trail/company
in Platte

# A legal set of player orders for image checks and the full campaign test.
+ FreightRun
  -> .opening
    game = Company.new(1849)
    orders = [["depart",0,0],["found",0,0],["Farm",1,0],["Logging camp",-1,0],
      ["next",0,0],["Iron pit",-1,1],["Forge",0,1],["move",-3,-1],
      ["next",0,0],["Cottage",1,1],["hire",0,0],["Farm",-2,1],
      ["next",0,0],["move",0,0],["boards",0,0],["next",0,0],["Cottage",-2,2]]
    orders.each ->(a)
      raise "Opening failed [a] week [game.week] timber [game.wood]" if !game.act(a[0],game.grid.index(a[1],a[2]))
    game

  -> .finish(game)
    while game.outcome == ""
      home = game.valley.start
      game.act("ship",home) if game.tools >= 3
      game.act("hire",home) if game.people < 9 && game.cash >= 4 && game.food >= 12 && game.orders > 0
      break if game.outcome != ""
      game.act("next",home)
    game
