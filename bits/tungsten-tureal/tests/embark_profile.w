# Load the shipped campaign with a fresh library in a new process.
# The shortcut selects Crown before drawing Lantern Bay. The atlas path
# draws both the starting island and its map before switching campaigns.
use ../game/app
GC.enable

-> visit(app,name,sharing)
  start = ccall("w_tu_fence_time")
  app.act("map13")
  ready = ccall("w_tu_fence_time")
  app.frame()
  first = ccall("w_tu_fence_time")
  app.frame()
  second = ccall("w_tu_fence_time")
  raise "Missing chart" if app.browsing || app.session.title != "Crown Inlet" || app.scenery.missing > 0
  raise "Graphics fallback" if app.coast.film_error != ""
  key = app.session.level.details.keys.first
  memory = app.scenery.model_storage(key)
  if sharing
    raise "Expected shared textures" if memory.count != 4 || memory.saved != 2*memory.bytes
  else
    raise "Expected private textures" if memory.count != 12 || memory.saved != 0
  << "Visit [name] [(ready-start)*1000] [(first-ready)*1000] [(first-start)*1000] [(second-first)*1000]"

args = argv()
raise "Supply assets, shortcut or atlas and shared or private" if args.size != 3 || !["shortcut","atlas"].include?(args[1]) || !["shared","private"].include?(args[2])
sharing = args[2] == "shared"
raise "Window" if !ccall("w_tu_open","Crown Inlet startup",1440,900,true)
begin
  root = "build/embark-"+Random.uuid.to_s
  start = ccall("w_tu_fence_time")
  game = Tidelight:App.new(args[0],root,true)
  init = (ccall("w_tu_fence_time")-start)*1000
  << "Setup [init]"
  begin
    raise "Existing player" if game.session.library.keys.size > 0
    game.coast.scene.share_maps = sharing
    if args[1] == "atlas"
      game.frame()
      game.act("atlas")
      game.frame()
    visit(game,args[1],sharing)
    game.act("map0")
    game.frame()
    game.act("atlas")
    game.frame()
    visit(game,"return",sharing)
    stats = Tureal:ShaderStages.new
    << "Stages [stats.compiled] [stats.hits] [stats.links] [stats.evicted] [stats.resident] [stats.bytes]"
  ensure
    game.coast.scene.close
ensure
  ccall("w_tu_close")
