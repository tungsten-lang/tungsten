use trail/player
GC.enable

args = argv()
photo = nil
seed = 1849
journal = nil
icon = nil
routes = false
metal = Tureal:MetalMap.available?
i = 0
while i < args.size
  if args[i] == "--crossroads"
    routes = true
    i += 1
    next
  if args[i] == "--metal" || args[i] == "--portable"
    metal = args[i] == "--metal"
    i += 1
    next
  raise "Use --seed N, --journal FILE or --capture FILE.png" if i+1 >= args.size
  case args[i]
  when "--seed"
    seed = args[i+1].to_i
  when "--capture"
    photo = args[i+1]
  when "--icon"
    icon = args[i+1]
  when "--journal"
    journal = args[i+1]
  else
    raise "Unknown option"
  i += 2
dir = ccall("w_tu_dir")
assets = dir+"../Resources/assets"
assets = dir+"../assets" if !File.directory?(assets)
assets = "assets" if !File.directory?(assets)
storage = Env.get("PLATTE_HOME") || (Env.get("HOME") || ".")+"/.tureal/platte"
if metal && icon == nil
  raise "Cannot open Metal" if !ccall("w_tu_open_metal","Trail & Error - Platte Valley (Metal)",1440,900,photo != nil)
else
  raise "Cannot open the valley" if !ccall("w_tu_open","Trail & Error - Platte Valley",icon ? 1024 : 1440,icon ? 1024 : 900,photo != nil || icon != nil)
begin
  if icon != nil
    printer = Platte:Printer.new(Tureal:Hud.new)
    ccall("w_tu_begin",0x182f30ff)
    printer.seal(512,512,19)
    raise "Icon export failed" if !ccall("w_tu_capture",icon)
    ccall("w_tu_end")
  else
    raise "Choose a journal or Crossroads" if journal != nil && routes
    app = Platte:Player.new(assets,storage+"/expedition.trail",seed,metal)
    app.start(Platte:Company.restore(File.read(journal))) if journal != nil
    app.dispatch("crossroads") if routes
    if photo != nil
      app.frame(~1.5,true,-1,-1,false,photo)
      if metal
        stats = app.board.scene.stats
        << "Metal   [stats[1]] triangles   [stats[2]]x MSAA   GPU [stats[0]] ms   drawable [stats[5]]"
    else
      app.run
    app.close
ensure
  ccall("w_tu_close")
