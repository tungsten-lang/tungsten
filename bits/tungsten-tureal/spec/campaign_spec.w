use ../game/session

# Winning witnesses use only normal game commands. Each day change consumes
# an order (-1). Repeated shoal indices build a crossing, then step onto it.
assets = File.join(__DIR__, "../assets")
root = File.join(Env.get("TMPDIR") || "/tmp","tidelight-campaign-" + Random.uuid.to_s)
s = Tidelight:Session.new(assets,root)
campaign = ["haven","sound","reach","drift","split","last","strait","market","bell","saltglass","breakers","sunbreak","stillwater","crown"]
routes = campaign.map ->(name)
  File.read(File.join(__DIR__, "../tests/[name].route")).strip.split(" ").map ->(i) i.to_i
raise "Missing campaign route" if routes.size != s.names.size
begin
  routes.each_with_index ->(orders, index)
    s.embark(index)
    orders.each ->(i)
      raise "Rejected [i] in [s.title] on day [s.voyage.day]" if !s.order(i)
    raise "No victory in [s.title]" if s.voyage.status != "won"
    raise "record" if s.records[index] == nil || s.records[index].log != orders
    << "PASS [s.title] on day [s.voyage.day] of [s.level.days]"
  raise "Bundled campaign imports" if s.library.keys != s.level.imports.sort || s.library.keys.size != 3
  # A slower completion must not replace the faster one.
  s.embark(3)
  s.order(-1)
  s.order(-1)
  routes[3].each ->(i) s.order(i)
  raise "slower" if s.voyage.status != "won" || s.records[3].day != 3
  resumed = Tidelight:Session.new(assets,root)
  resumed.order(143)
  resumed.watch(5)
  raise "read only" if resumed.mode != "replay" || resumed.order(-1)
  resumed.seek(1000)
  raise "playback" if resumed.voyage.status != "won" || resumed.replay.running || resumed.voyage.rescued != 3
  resumed.seek(2)
  raise "rewind" if resumed.voyage.log != routes[5].slice(0,2) || resumed.voyage.day != 1
  r = resumed.replay
  raise "timeline" if r.target(r.position(345),345) != 2 || r.target(-1,345) != 0 || r.target(346,345) != r.length
  resumed.stop_replay
  raise "resume" if resumed.voyage.log != [143] || resumed.title != "Lantern Bay"
  << "PASS best times, validated playback, rewind and resume"
ensure
  routes.each_with_index ->(orders,index)
    path = s.record_path(index)
    File.delete(path) if File.file?(path)
  File.rmdir(root + "/records") if File.directory?(root + "/records")
  s.library.keys.each ->(key)
    File.delete(s.library.path(key))
    File.delete(s.library.root+"/"+key+"/name.txt")
    File.rmdir(s.library.root+"/"+key)
  File.rmdir(s.library.root) if File.directory?(s.library.root)
  File.rmdir(root) if File.directory?(root)
