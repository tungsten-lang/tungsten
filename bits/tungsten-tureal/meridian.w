use demo/player
GC.enable
args = argv()
capture = args.size == 2 && args[0] == "--capture"
record = args.size == 3 && ["--record","--record-gallery","--record-silver","--record-rift","--record-orrery","--record-silk","--record-scale","--record-constellation","--record-beacon"].include?(args[0])
flight = (args.size == 1 || (args.size == 2 && (["--sustain","--opening"].include?(args[1]) || (args[0] == "--benchmark-beacon" && args[1] == "--close-up")))) && ["--benchmark-beacon","--benchmark-valley"].include?(args[0])
benchmark = flight || (args.size == 1 && ["--benchmark","--benchmark-silver","--benchmark-rift","--benchmark-orrery"].include?(args[0]))
Env.set("TUREAL_WINDOWED_CAPTURE","1") if flight
export_scene = args.size == 2 && args[0] == "--geometry"
poster = args.size == 2 && args[0] == "--poster"
gallery = args.size == 1 && args[0] == "--gallery"
silver = args.size == 1 && args[0] == "--silver"
silk = args.size == 1 && args[0] == "--silk"
rift = args.size == 1 && args[0] == "--rift"
orrery = args.size == 1 && args[0] == "--orrery"
beacon = args.size == 1 && ["--beacon","--valley"].include?(args[0])
stars = args.size == 1 && args[0] == "--constellation"
eclipse = args.size == 1 && args[0] == "--eclipse"
study = args.size == 2 && ["--capture-beacon","--capture-silver","--capture-rift","--capture-orrery","--capture-silk"].include?(args[0])
hidden = capture || record || benchmark || export_scene || poster || study
raise "Usage: meridian --beacon | --valley | --benchmark-beacon --sustain | --benchmark-beacon --close-up | --benchmark-valley --sustain | --constellation | --silk | --eclipse | --orrery | --rift | --gallery | --silver | --benchmark | --capture DIR | --record RGBA WAV | --geometry FILE.glb | --poster STEM" if !hidden && !beacon && !stars && !silk && !gallery && !silver && !rift && !orrery && !eclipse && args.size > 0
dir = ccall("w_tu_dir")
root = dir+"../Resources/"
root = dir+"../" if !File.directory?(root+"demo")
root = "" if !File.directory?(root+"demo")
title = "Meridian    /    Tureal     -     H for controls"
if flight || (beacon && ccall("w_tu_metal_available"))
  raise "Could not open the Metal compositor" if !ccall("w_tu_open_metal",title,1920,1080,hidden)
else
  raise "Could not open the renderer" if !ccall("w_tu_open",title,hidden ? 1920 : 1440,hidden ? 1080 : 810,hidden)
begin
  player = Meridian:Player.new(root+"assets",root+"demo/shaders",export_scene)
  if capture
    player.capture(args[1])
  elsif study
    if args[0] == "--capture-beacon"
      player.beacon_study(args[1])
    elsif args[0] == "--capture-silk"
      player.silk_study(args[1])
    elsif args[0] == "--capture-orrery"
      player.orrery_study(args[1])
    elsif args[0] == "--capture-rift"
      player.frontier(args[1])
    else
      player.silver(args[1])
  elsif record
    player.record(args[1],args[2],args[0] == "--record-gallery",args[0] == "--record-silver",args[0] == "--record-rift",args[0] == "--record-orrery",args[0] == "--record-silk",args[0] == "--record-scale",args[0] == "--record-constellation",args[0] == "--record-beacon")
  elsif benchmark
    if flight
      player.beacon_benchmark(args.size == 1 ? 6 : (args[1] == "--sustain" ? 18 : (args[1] == "--close-up" ? 2 : 1)),args[0] == "--benchmark-valley")
    elsif args[0] == "--benchmark-orrery"
      player.orrery_benchmark
    elsif args[0] == "--benchmark-rift"
      player.frontier_benchmark
    elsif args[0] == "--benchmark-silver"
      player.silver_benchmark
    else
      player.benchmark
  elsif export_scene
    player.tour.cue(~3.8)
    player.hall.export(args[1],player.tour.time)
  elsif poster
    player.snap(args[1],~24.0)
  else
    player.room(true) if gallery
    player.room(true,true) if silver
    player.room(false,false,true) if rift
    player.room(false,false,false,true,eclipse) if orrery || eclipse
    player.silk if silk
    player.constellation if stars
    player.beacon(args[0] == "--valley") if beacon
    player.run
  player.close
ensure
  ccall("w_tu_close")
