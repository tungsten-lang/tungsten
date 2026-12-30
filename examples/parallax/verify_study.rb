require "json"
require "digest"
Dir.chdir(__dir__)
# Study visits every second substep, and all the diagnostic times between
# frames 1170 and 1350 coincide with diagnostic times in the main render.
heats = File.readlines("research/timing.txt").grep(/^heat [0-9]/).to_h do |line|
  fields = line.split
  [Integer(fields[1]), fields.drop(2).map { |v| Float(v) }]
end
found = File.readlines("research/study.txt").grep(/^study [0-9]/).map do |line|
  _, index, *totals = line.split
  f = 1160 + Integer(index)/3
  raise "different instrument reading on frame #{f}" unless totals.map { |v| Float(v) } == heats.fetch(f).values_at(2,8,11,6)
  f
end
raise "missing study samples" unless found == (1170..1350).step(15).to_a
puts "All #{found.size} shared study samples match the film"
flights = File.binread(".build/flights.bin").unpack("e*").each_slice(40).to_a
parents, children = flights.partition { |f| f[32]<0 }
children.select! { |f| flights.fetch(f[32].to_i)[15]>0 }
frames = File.readlines("research/return.txt").grep(/^return /).map do |line|
  tick, *actual = line.split.drop(1).map(&:to_i)
  hit = flights.select { |f| f[15]>0 && f[15]<=tick }
  expected = [parents.count { |f| f[3]<=tick }, hit.size,
              children.count { |f| flights.fetch(f[32].to_i)[15]<=tick }, hit.count { |f| f[24]>0 }]
  raise "different impact readings at tick #{tick}" unless expected==actual
  tick
end
raise "missing return samples" unless frames == (7830..8160).step(30).to_a+[8189]
puts "All #{frames.size} return samples agree with the impact trace"
# Track both solo families, including satellites outside the tracking lens.
log = File.readlines("research/cascade.txt")
shots = log.grep(/^cascade /).map { |line| line.split.drop(1).map(&:to_f) }
raise "missing cascade shots" unless shots.map(&:first)==[7950,8364]
tracking = log.grep(/^tracking /).to_h do |line|
  tick, *vals = line.split.drop(1).map(&:to_f)
  [tick.to_i,vals]
end
shots.each_with_index do |(origin,site,birth,first,hits,children,air,vents),part|
  start = origin.to_i
  tree = flights.select { |f| f.take(2)==[site,birth] }
  raise "wrong splash onset" unless first==tree.first[15]
  raise "incomplete splash" unless tree.all? { |f| f[15].between?(start,start+359) }
  raise "wrong splash sound" unless [hits,children,air,vents] == [tree.size,tree.size-1,
    tree.count { |f| f[25].between?(start,start+359) }, tree.count { |f| f[31].between?(start,start+359) }]
  raise "missing cascade depth" if part==0 && tree.map { |f| f[2] }.max<2
  raise "missing rim breakup" if part==1 && tree.first[39]<1
  chain = [tree.first]
  while chain.last[34]>0
    parent = flights.index(chain.last)
    chain << tree.find { |c| c[32]==parent && c[33]==0 }
  end
  ((0..345).step(15).to_a+[359]).each do |offset|
    tick = start+offset
    tracked = chain.reverse.find { |f| f[3]<=tick }
    done = tree.select { |f| f[15]<=tick }
    gen,count,ejecta,microns = tracking.fetch(tick)
    raise "wrong tracked branch at #{tick}" unless [gen,count,ejecta]==[tracked[2],done.size,done.sum { |f| f[34] }] &&
      (microns-1e6*tracked[23]).abs<=0.051
  end
  puts "Site #{site.to_i} born at #{birth.to_i} matched #{tree.size} landings, #{air.to_i} air pockets and #{vents.to_i} vents."
end
# The replay lens and microphone consume the same input and product records.
macro = File.readlines("research/midair.txt")
measurements = macro.grep(/^macro /)
raise "missing macro data" unless measurements.size==3
measurements.each_with_index do |line,i|
  part,tick,outcome,slow,a,b,speed,angle,we,peak = line.split.drop(1).map(&:to_f)
  e = File.binread(".build/macro#{i+1}.bin").unpack("e*")
  raise "wrong collision state" unless e.size==232 && part==i+1 && e[0]==tick && e[1]==outcome && outcome==part &&
    slow==[1200,1200,3600][i] && peak.positive? && [a,b]==e[20,2].map { |r| (r*1e6).round } &&
    (speed-e[11]).abs<0.00051 && (angle-Math.asin(e[15])*180/Math::PI).abs<0.051 && (we-e[16]).abs<0.0051
end
volume = macro.grep(/^volume /).map { |line| Float(line.split.last) }
raise "unbalanced necks" unless volume.size==3 && volume.all? { |x| x.between?(0,0.003) }
puts "All three macro plates match their collision states. Maximum relative volume residual #{volume.max}."
require_relative "films"
film_log = File.readlines("research/hotmetal.txt")
plates = film_log.grep(/^film /)
raise "missing W shots" unless plates.size==3
pulses = File.binread(".build/caps.bin").unpack("e*").each_slice(4).to_a
counts = film_log.grep(/^pulses /).map { |l| l.split.last.to_i }
raise "missing vent pulses" unless counts.size==2 && counts.sum==pulses.size
plates.each_with_index do |line,j|
  part,origin,speed,*stats = line.split.drop(1).map(&:to_f)
  events = Films.read(j==2 ? ".build/lift.bin" : ".build/boil.bin")
  play = ->(tick) { ((tick-origin)*speed*80/3.0+0.5).to_i }
  expected = [events.count { |e| e[0]==e[27] && play.call(e[0]).between?(0,287998) },
              events.count { |e| e[16]>0 && play.call(e[0])<288000 && play.call(e[1])>0 },
              events.count { |e| e[15]>0 && play.call(e[1]).between?(0,287998) }]
  raise "wrong W sound timing" unless part==j && stats.take(3)==expected && stats.last>0
  next if j==2
  raise "wrong pulses" unless counts[j]==pulses.count { |e| play.call(e[1]).between?(0,287998) }
end
puts "HotMetal matched both W contacts, one lift and #{counts.sum} vent pulses."
require_relative "verify_residue"
require_relative "verify_flakes"
FlakeChecks.closeup
hashes = []

{"Boiling"=>600, "Return"=>360, "Cascade"=>720, "Midair"=>540, "HotMetal"=>540, "Flakes"=>900, "Residue"=>600, "Solos"=>180}.each do |name, n|
  file = "release/#{name}.mp4"
  desc = {source: File.expand_path(file), options: {width: 1920, height: 1080, rate: [30,1], frames: n, codec: "h264", tc_start: nil}}
  key = name == "Boiling" ? "study" : name.downcase
  cfg = ".build/#{key}-qc.json"
  log = "research/#{key}-qc.json"
  File.write(cfg, JSON.dump(desc))
  ok = system(".build/av", "verify", cfg, out: log)
  abort File.read(log) unless ok
  data = JSON.parse(File.read(log))
  abort data.to_s unless data["ok"] && data["checks"].all? { |row| row.fetch("ok") }
  puts "#{name} passed #{data["checks"].size} Tungsten AV checks"
  hashes << file
end
hashes << "release/Solos.wav" << "release/Cascade-Sound.wav" << "release/Midair-Sound.wav" << "release/HotMetal-Sound.wav" << "release/Residue-Sound.wav" << "release/Flakes-Sound.wav"
File.write("research/study.sha256", hashes.map { |f| "#{Digest::SHA256.file(f).hexdigest}  #{f}\n" }.join)
