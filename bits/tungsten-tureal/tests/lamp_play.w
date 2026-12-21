# Two independent simulations and GPU caches. The baseline reproduces
# the original hand-tracked crew sphere. Sample a stationary breathing
# actor with a moving lamp and the default graphics, HUD and resolution.
use ../game/app
GC.enable

-> player(map,optimized)
  game = Tidelight:App.new("assets","build/lamps-"+Random.uuid.to_s,true)
  game.act("map[map]")
  atlas = game.coast.scene.local_shadows
  if !optimized
    atlas.indexed = false
    atlas.range_culling = false
    atlas.track_poses = false
  else
    raise "Default settings" if !atlas.indexed || !atlas.range_culling || !atlas.track_poses
  game.coast.settle
  game

-> play_frame(game,compare)
  coast = game.coast
  atlas = coast.scene.local_shadows
  start = ccall("w_tu_time")
  if !atlas.track_poses
    actor = coast.courier
    atlas.track(actor.x,actor.y+~0.46,actor.z,~0.83)
  game.frame()
  finish = ccall("w_tu_time")
  raise "Fallback" if coast.film_error != "" || !coast.courier.visible || atlas.faces == 0
  if compare
    pixels = ByteArray.new(1440*900*4)
    raise "Read" if !ccall("w_tu_read_rgba",pixels)
    return [pixels,atlas.snapshot]
  [(finish-start)*1000,atlas.ms,atlas.faces,atlas.calls,atlas.triangles,ccall("w_tu_last_wait")]

raise "Window" if !ccall("w_tu_open","Lamp frames",1440,900,true)
begin
  bench = argv().include?("--bench")
  << "chart frame mode frame_ms submit_ms faces calls triangles wait_ms" if bench
  [7,12].each ->(map)
    games = [player(map,false),player(map,true)]
    begin
      samples = bench ? 96 : 16
      (samples+8).times ->(i)
        pair = [nil,nil]
        2.times ->(k)
          side = (i+k)%2
          pair[side] = play_frame(games[side],!bench)
        if !bench
          raise "Map [map] shadow atlas [i]" if pair[0][1] == nil || pair[0][1] != pair[1][1]
          raise "Map [map] final pixels [i]" if pair[0][0] != pair[1][0]
        elsif i >= 8
          << "map[map] [i] original [pair[0].join(" ")]"
          << "map[map] [i] current [pair[1].join(" ")]"
      << "PASS map [map] [samples+8] consecutive RGBA frames and shadow maps" if !bench
    ensure
      games.each ->(game) game.coast.scene.close
ensure
  ccall("w_tu_close")
