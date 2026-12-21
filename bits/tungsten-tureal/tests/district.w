use ../game/app

# Deliberately dense stress chart with static buildings, animated rotors,
# bobbing hulls and pre-existing shoreline markers. No user data involved.
-> district(dense,root = nil)
  app = Tidelight:App.new("assets",root || "build/district-"+Random.uuid.to_s,true)
  app.act("map6")
  app.act("edit")
  level = app.session.level
  g = level.grid
  if dense
    level.props.keys.each ->(i) level.props.delete(i)
    keys = ["mill","jetty","camp","buoy","cutter"]
    g.count.times ->(i)
      x = i%g.width
      z = i / g.width
      if (x+z)%2 == 0
        level.props[i] = Tidelight:Prop.new(keys[(x+3*z)%5],i%24,65+i%42)
  16.times ->(j)
    i = g.index(32+j,44)
    g.tiles[i] = "g"
    g.heights[i] = 1
  app.rebuild
  app.camera.reset(40,44,~12.5)
  app.coast.settle
  app
