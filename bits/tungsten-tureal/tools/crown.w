# Regenerate the campaign chart and its portable asset library.
use ../game/voyage
use ../lib/reduced_model
GC.enable
args = argv()
raise "Supply the balloon and a fresh output folder" if args.size != 2 || File.exist?(args[1])
folder = args[1]
level = Tidelight:Island.new(23,17,7)
g = level.grid
coast = [
  ".......................",
  ".........fg^fg.........",
  "........gggfgfg........",
  ".......fgfgRPggg.......",
  "........^ggggff........",
  "...fg....ffgg^...fg....",
  "..ggfg.....~....fg^g...",
  ".gg^gg...fgggf...gggf..",
  ".gffgg..gggggfg..fgfg..",
  "..gggg..fggfggg..ggggg.",
  ".ggBggssgggggggssggBgg.",
  ".fggfg..gggHMfg..ggfg..",
  "..fgf...fggggg...gfg...",
  ".........fgfg..........",
  "..........gg...........",
  ".......................",
  "......................."]
coast.each_with_index ->(row,z)
  raise "Width [z]" if row.size != g.width
  row.size.times ->(x)
    i = g.index(x,z)
    tile = row[x]
    g.tiles[i] = tile
    if !".s~".include?(tile)
      h = (x+z)%2
      h = 2 if z < 10 && (x < 5 || x > 17 || z < 3)
      h = 3 if tile == "^"
      g.heights[i] = h
      if tile == "g" && (x+z*2)%3 != 0
        level.flora[i] = [(x+3*z)%3,(x+z)%2 == 0 ? 6 : 10]
level.schedule("LLHHHLL")
level.sea = Tidelight:SeaState.new(5,2,2,2,1,1)
level.weather = Tidelight:Weather.new(3,2,6,2,2)
[[1,9,"jetty",6,119],[10,13,"jetty",3,123],[18,7,"mill",2,155],[3,7,"mill",6,138],[13,2,"mill",9,160],[9,9,"pennant",0,148],[13,10,"pennant",6,130],[5,9,"pennant",3,108],[17,11,"pennant",7,119],[8,4,"camp",4,95],[9,3,"pennant",2,124],[1,12,"buoy",6,118],[20,13,"buoy",4,130],[7,8,"cutter",13,142],[14,6,"cutter",8,132],[6,13,"cutter",17,161],[15,12,"cutter",3,149],[13,15,"cutter",20,124]].each ->(row)
  index = g.index(row[0],row[1])
  level.props[index] = Tidelight:Prop.new(row[2],row[3],row[4],0,0,row[2] == "cutter" ? -11 : 0)
  level.flora.delete(index)
[[11,5,"wind"],[7,10,"bell"],[10,13,"chimes"],[18,12,"gulls"],[4,8,"breakers"]].each ->(row)
  level.sounds[g.index(row[0],row[1])] = Tidelight:Emitter.new(row[2],35,7,"always")
[[10,12],[12,12],[13,9],[11,5],[4,9],[18,10]].each ->(row)
  level.lamps[g.index(row[0],row[1])] = Tidelight:Lamp.new(0,5,4,5,0,"night",2,3)

# The east and west lights are linked by flats. The wind camp is reached
# by a permanent crossing. Check a solution before publishing the chart.
route = File.read("tests/crown.route").strip.split(" ")
voyage = Tidelight:Voyage.new(level)
route.each ->(word)
  raise "Rejected [word] from [voyage.pos] on day [voyage.day], [voyage.ap] AP" if !voyage.command(word.to_i)
raise "No solution" if voyage.status != "won"

library = Tureal:Library.new(folder+"/library")
key = library.add(args[0])
levels = {}
levels[key] = []
[[198,50],[98,12]].each ->(rule)
  # Use the full mesh for both reductions, keeping the same pivot and UVs.
  model = Tureal:ReducedModel.from_library(library,key,rule[1])
  << "Skylark [model.before] to [model.after]"
  levels[key].push([rule[0],model.key])
level.set_details(levels)
[[11,15,200,96],[8,14,138,55],[16,14,154,68],[4,13,127,65],[18,13,110,76],[7,11,89,100],[14,12,114,94],[10,8,111,75],[12,8,96,96],[6,6,161,84],[16,5,178,67],[4,4,95,83],[10,2,106,94],[19,6,114,77],[2,9,127,72],[20,9,134,95]].each_with_index ->(row,i)
  id = g.index(row[0],row[1])
  raise "Obstructed [id]" if level.props[id] != nil || !"g.".include?(g.tiles[id])
  level.props[id] = Tidelight:Prop.new(key,(i*7+1)%24,row[2],0,0,row[3])
  level.flora.delete(id)
File.write(folder+"/crown.isle",level.encode)
<< "Crown Inlet, [route.size] orders, day [voyage.day], [voyage.ap] AP remaining"
