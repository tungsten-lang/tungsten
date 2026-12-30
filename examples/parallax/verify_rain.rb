# A Flight is ten float4s. The GPU appends in scheduling order, always
# after a parent's creation step. Give each drop a deterministic preorder
# ID using its source bubble and the sibling indices along its path.
require "digest"
require_relative "collisions"
require_relative "films"
require_relative "deposits"
def flights(name)
  raw = File.binread(".build/#{name}.rain")
  raise "partial flight record" unless raw.bytesize % 160 == 0
  rows = raw.unpack("e*").each_slice(40).to_a
  paths = []
  rows.each_with_index do |f,i|
    parent, sibling = f[32,2].map(&:to_i)
    raise "bad branch" unless f.all?(&:finite?) && parent == f[32] && sibling == f[33] &&
      sibling >= 0 && parent >= -1 && parent < i
    paths << (parent == -1 ? f.take(2) : paths.fetch(parent) + [sibling])
  end
  raise "duplicate parcel" unless paths.uniq.size == rows.size
  order = rows.each_index.sort_by { |i| paths[i] }
  indices = order.each_with_index.to_h
  canonical = order.map do |i|
    f = rows[i]
    f[32] = indices.fetch(f[32].to_i).to_f if f[32]>=0
    f
  end
  samples = Films.read(".build/#{name}.wall")
  [canonical,Films.reindex(samples,indices),Collisions.reindex(Collisions.read(".build/#{name}.air"),indices),
    Deposits.read(name,samples,indices)]
end

def reserved_at(data, f)
  f[32]<0 ? f[3] : data.fetch(f[32].to_i)[15].abs
end

def as_of(data,events,films,tick)
  indices = {}
  subset = data.each_with_index.filter_map do |src,i|
    # Ejecta are reserved at impact, even before their launch tick.
    next if reserved_at(data,src)>tick
    f = src.dup
    indices[i] = indices.size
    f[32] = indices.fetch(f[32].to_i).to_f if f[32]>=0
    if f[15].abs > tick || f[15].zero?
      f[12,11] = [0.0]*11
      f[24,8] = [0.0]*8
      f[34] = 0.0
      f[36,4] = [0.0]*4
    elsif f[31] > tick
      f[28,4] = [0.0]*4
    end
    f
  end
  [subset,Films.reindex(films.select { |e| e[1]<=tick && e[0]<tick },indices),Collisions.reindex(events.select { |e| e[0]<=tick },indices),indices]
end
path = ".build/flights.bin"
if ARGV.any?
  data = File.binread(path).unpack("e*").each_slice(40).to_a
  samples = Films.read(".build/films.bin")
  events = Collisions.read(".build/collisions.bin")
  ARGV.each do |name|
    stop = {"print"=>8994,"seal"=>8394,"cold"=>0,"study"=>8158,"return"=>8189,"cascade"=>8723,"prefix"=>8994}.fetch(name)
    expected,history,contacts,indices = as_of(data,events,samples,stop)
    rows,films,recorded,ash = flights(name)
    Deposits.replay(name,ash,stop,indices)
    raise "#{name} different W history #{history.size} vs #{films.size}" unless films==history
    raise "#{name} different collision history" unless recorded == contacts
    raise "different final positions" if %w[print prefix].include?(name) && rows != data
    actual = as_of(rows,recorded,films,stop).first
    raise "#{name} different flight count #{actual.size} vs #{expected.size}" unless rows.size == actual.size && actual.size == expected.size
    actual.zip(expected).each do |a,b|
      raise "#{name} different flight #{a.inspect} vs #{b.inspect}" unless a == b
    end
    puts "#{name} matched #{actual.size} flight segments, #{recorded.size} midair contacts with #{films.size} film samples and #{ash.first.size} residue samples"
  end
  exit
end

# Independently evaluate the optical packet threshold at the first 30 fps
# master frame after impact. Count sources, including off-camera waves.
def ripple?(f)
  return false if f[15]<=0 || f[17]<0.38 || f[19]<0.01
  t = ((f[15]/6).ceil*6-f[15])/1800
  r = f[23]
  k = 0.58/[0.00014,r].max
  mu = 0.00345+(0.056-0.00345)*(1+(3.313*f[19]/r)**2)**(-0.3216)
  amp = r*[1.45,0.63*Math.sqrt(f[26])].min*f[17]
  amp*Math.exp(-2*mu/1060*k*k*t) >= 1.5e-6
end

data,samples,events,ash = flights("inspect")
films,rebounds = Films.validate(samples,data)
deposits = Deposits.validate(ash,samples,films)
ended,products = Collisions.validate(events,data,films,rebounds)
raise "missing return paths" if data.empty?
pending,landed = data.reject { |f| f[15]<0 }.partition { |f| f[15].zero? }
branches = data.each_with_index.reject { |_,i| products.key?(i) || rebounds.key?(i) }.map(&:first).group_by { |f| f[32].to_i }
bubbles = File.binread(".build/lifetimes.bin").unpack("e*").each_slice(24).to_h { |b| [b.values_at(6,0),b] }
data.each_with_index do |f,i|
  site,birth,generation,launch = f
  source = bubbles.fetch([site,birth])
  raise "invalid flight" unless source[23]>0 && launch>source[3] &&
    (f[15].zero? || f[15].abs>launch) && f[7]>0 && f[23]>0 && f[11]>=0
  mass = 1e13*(4*Math::PI/3)*1060*f[23]**3
  # A rebound inherits its parent's rounded radius. Check the actual
  # volume ratio and bound the float32 roundoff of the new radius.
  if rebounds.key?(i)
    parent=data.fetch(rebounds.fetch(i))
    expected=parent[23]*Math.cbrt(f[7]/parent[7])
    ulp=Math.ldexp(1.0,Math.frexp(expected).last-24)
    raise "wrong rebound volume" if (f[23]-expected).abs>3*ulp
  else
    raise "missing spray volume" if (f[7]-mass).abs > 1.1
  end
  if products.key?(i) || rebounds.key?(i)
    raise "missing collision parent" if f[32]<0
  elsif f[32]>=0
    mother = data.fetch(f[32].to_i)
    raise "unrelated child" unless mother.take(2)==f.take(2) && generation==mother[2]+1
    raise "impossible child" unless mother[15]>0 && launch>mother[15].ceil && f[23]<mother[23]
    expected_heat = mother[11]*f[7]/mother[7]
    raise "wrong heat share" unless (f[11]-expected_heat).abs < 1.0
  else
    raise "invalid root" unless generation.zero? && f[33].zero?
  end
  siblings = branches.fetch(i,[])
  raise "missing siblings" unless f[34]==siblings.size && siblings.each_with_index.all? { |c,j| c[33]==j }
  raise "identical sibling phases" unless siblings.uniq { |c| c[35] }.size==siblings.size
  raise "liquid overdraw" unless siblings.sum { |c| c[7] } < f[7] && siblings.sum { |c| c[11] } <= f[11]
  raise "splash over budget" unless f[36..39].all? { |x| x>=0 } && f[37]+f[38] <= f[36]*1.00001
  surface = siblings.sum { |c| 4*Math::PI*0.05589*c[23]**2 }
  # Reconstruct relative launch velocity and the lift allowance from
  # recorded world positions, subtracting advection before pinch-off.
  work = siblings.sum do |c|
    dt = (c[3]-f[15])/1800
    v2 = 3.times.sum { |axis| (c[8+axis]-f[20+axis])**2 }
    lift2 = 3.times.sum { |axis| ((c[4+axis]-f[12+axis])*0.06-f[20+axis]*dt)**2 }
    c[7]*1e-13*(0.5*v2+9.81*Math.sqrt(lift2))
  end
  raise "incorrect surface work" if (surface-f[37]).abs > surface*1e-5
  raise "wrong launch work" if (work-f[38]).abs > work*1e-4
  raise "bad rim count" unless (f[34]-f[39]).between?(0,1)
  if f[15]<=0
    raise "premature impact" unless f[24..31].all?(&:zero?) && f[36..39].all?(&:zero?) && siblings.empty?
    next
  end
  raise "invalid incidence" unless (f[16..18].sum { |x| x*x }-1).abs<1e-5 && f[19]>=0
  raise "incorrect Weber number" if (f[26]-2*1060*f[19]**2*f[23]/0.05589).abs > 0.0001
  available = 4*Math::PI*0.05589*f[23]**2 + 0.5*f[7]*1e-13*f[19]**2
  raise "budget exceeds incident energy" if f[36] > available
  if f[24]>0
    raise "air trapped out of order" unless f[25]>f[15] && (f[31].zero? || f[31]>f[25])
  else
    raise "spurious air release" unless f[25]==0 && f[31]==0
  end
end
snapshots = File.readlines(".build/stills.log").grep(/^rain /)
raise "missing mass samples" unless snapshots.size==31
parents,children=data.partition { |f| f[32]<0 }
splash = children.select { |f| data[f[32].to_i][15]>0 }
wall = File.readlines(".build/stills.log").grep(/^wall /).to_h do |line|
  _,frame,mass,debit,n=line.split
  [frame,[mass.to_f,debit.to_i,n.to_i]]
end
snapshots.each do |line|
  _,frame,mass,heat,*counts=line.split
  tick=frame.to_i*6
  launched=parents.select { |f| f[3]<=tick }
  reserved=children.select { |f| reserved_at(data,f)<=tick }
  outstanding=(launched+reserved).select { |f| f[15].zero? || f[15].abs>tick }
  hit=data.select { |f| f[15]>0 && f[15]<=tick }
  subset=samples.select { |e| e[1]<=tick && e[0]<tick }
  inventory=wall.fetch(frame)
  raise "wall ledger #{frame}" unless inventory==[subset.sum { |e| e[16] }/10000,subset.sum { |e| e[17] },subset.size]
  # Flight launch records are immutable. Apply changes only for drops
  # still on the W at this time. A rebound carries its own new inventory.
  bound=subset.group_by { |e| e[2].to_i }.values.map(&:last).reject { |e| e[3]>=0 }
  mass_delta=bound.sum { |e| (e[23]==2 ? 0 : e[18])-data.fetch(e[2].to_i)[7] }
  heat_delta=bound.sum { |e| (e[23]==2 ? 0 : e[19])-data.fetch(e[2].to_i)[11] }
  raise "wrong inventory on #{frame}" if ((outstanding.sum { |f| f[7] }+mass_delta)*1e-4 - mass.to_f).abs>0.01 ||
    ((outstanding.sum { |f| f[11] }+heat_delta)*1e-9 - heat.to_f).abs>1e-6
  expected=[launched.size,hit.size,splash.count { |f| reserved_at(data,f)<=tick },hit.count { |f| f[24]>0 },hit.count { |f| f[31]>0 && f[31]<=tick }]
  raise "bad spray counter on #{frame}" unless expected == counts.map(&:to_i)
end
raise "missing cascade" unless data.any? { |f| f[34]>1 } && landed.any? { |f| f[2]>1 } && data.any? { |f| f[31]>0 }
File.binwrite(path,data.flatten.pack("e*"))
puts "SHA256 #{Digest::SHA256.file(path).hexdigest}"
Collisions.export(events)
Films.export(samples,films)
puts "#{parents.size} jet drops, #{splash.size} splash drops, #{products.size} collision products, #{landed.size} impacts."
puts "#{landed.count { |f| ripple?(f) }} ripple sources above threshold on the first master frame after contact."
puts "Returned drops by number of children: #{landed.map { |f| f[34].to_i }.tally.sort.to_h}"
data.group_by { |f| f[2].to_i }.sort.each do |g, group|
  puts "Generation #{g}: #{group.size} flight segments, #{group.count { |f| f[15]>0 }} impacts, " \
       "#{group.count { |f| ripple?(f) }} ripple sources, #{group.count { |f| f[24]>0 }} air pockets, #{group.count { |f| f[31]>0 }} air releases."
end
puts "#{data.count { |f| f[24]>0 }} air pockets pinched off. #{data.count { |f| f[31]>0 }} resurfaced before the last step."
departed = parents.sum { |f| f[7] }*1e-7
retained = deposits.values.sum { |t| t.first[31] }*0.001 + wall.values.last.first*0.001 + snapshots.last.split[2].to_f*0.001
puts "%.4f mg ejected, %.4f mg returned. Peak sampled detached mass %.4f mg." % [departed,departed-retained,snapshots.map { |s| s.split[2].to_f }.max/1000]
puts "#{pending.size-deposits.size} liquid drops still outside the bath, #{films.size-rebounds.size-deposits.size} retained on the W at the last tick."
puts "First and last arrival at ticks %.3f and %.3f." % landed.map { |f| f[15] }.minmax
puts "31 independent in-flight mass, energy and event audits passed."

# One row per physical parcel. Parent IDs refer to the zero-based drop ID.
File.open("release/Droplets.csv", "w") do |file|
  file.puts %w[site bubble_birth_tick generation launch_tick radius_mm mass_ug heat_nJ
    launch_x_mm launch_y_mm launch_z_mm status impact_tick impact_film_s
    impact_x_mm impact_y_mm impact_z_mm normal_speed_m_s Weber Ohnesorge
    entrained_air_radius_um pinch_tick air_release_tick drop_id parent_id sibling_index children rim_drops
    breakup_budget_nJ surface_nJ launch_and_lift_nJ ripple_above_threshold formed_by_collision ended_by_collision second_parent_id rebound_parent_id].join(",")
  data.each_with_index do |r,i|
    landed = r[15]>0
    status = landed ? "returned" : (r[19].abs<1e-5 ? "on_W" : "in_flight")
    status = films[i].last[3]>=0 ? "rebounded" : "on_W" if films.key?(i)
    status = "deposit" if deposits.key?(i)
    status = "collision" if ended.key?(i)
    row = r[0,4].map(&:to_i) + [r[23]*1000,r[7]*1e-4,r[11].to_i] + r[4,3].map { |x| x*60 } + [status]
    row += landed ? [r[15], r[15]/180] + r[12,3].map { |x| x*60 } + r.values_at(19,26,27) : Array.new(8)
    row += [r[24]*1e6,r[25].to_i,r[31].to_i].map { |x| x if x>0 }
    row += [i, (r[32].to_i if r[32]>=0)] + r.values_at(33,34,39).map(&:to_i) + r[36,3].map { |x| x*1e9 }
    second = events.fetch(products[i])[3].to_i if products.key?(i)
    row += [ripple?(r),products[i],ended[i],second,rebounds[i]]
    file.puts row.map { |x| x.is_a?(Float) ? x.round(7) : x }.join(",")
  end
end
