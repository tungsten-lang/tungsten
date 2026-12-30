# Energy is measured relative to the 37 C bath. Compare independently
# integrated quantities at *every* snapshot, including the pre-contact ones.
file = ARGV.fetch(0, "research/timing.txt")
log = File.readlines(file)
def samples(log, label)
  rows = log.grep(/^#{label} [0-9]/)
  rows.to_h do |line|
    _, f, *values = line.split
    [Integer(f), values.map { |v| Float(v) }]
  end
end
heat = samples(log, "heat")
flow = samples(log, "flow")
ash = samples(log, "ash")
frames = [1051] + (1065..1485).step(15).to_a + [1499]
raise "missing thermal snapshot" unless heat.keys == frames && flow.keys == frames
max_metal = max_pool = max_vapor = max_marker = 0
energy_per_ug = (2256400 + 3594 * (100-37))*1e-9
heat.each do |frame, row|
  raise "nonfinite thermal state at #{frame}" unless row.size == 20 && row.all?(&:finite?)
  solid, film, wet, air, made, back, vent, merged, births, released, collapsed, burst,
    pockets, steam, condensed, bath, rise, steps, cooling, plume_error = row
  raise "steam enthalpy error" if plume_error > 0.0005
  max_metal = [max_metal, (solid-wet-air).abs].max
  solids = ash.fetch(frame)
  raise "invalid residue" unless solids.size==19 && solids.all?(&:finite?)
  raw, carbon, mineral, stored, received, loss, carried, chemistry, smoke, gas, dry,
    chips, char, ash_mass, hot, launch, cooled, returned, afloat = solids
  raise "missing flake heat" if (hot+cooled+returned-launch).abs>0.02
  raise "untracked flakes" if afloat<0 || afloat>chips+char+ash_mass+1e-5
  raw+=chips
  carbon+=char
  mineral+=ash_mass
  raise "negative residue" if [raw,carbon,mineral,stored,smoke,gas,dry].min<0
  raise "dry material lost on #{frame}" if (dry-raw-carbon-mineral-gas-smoke).abs>0.003
  raise "mineral inventory" if (mineral-0.045*dry).abs>0.0001
  # Only blood-derived mass belongs in this inventory. Oxygen is external.
  # Reaction heat is positive for oxidation, negative for pyrolysis.
  residue=(stored+loss+carried-chemistry+hot+cooled)*1e-6
  max_pool = [max_pool, (wet-film-bath-residue-(made-back)*energy_per_ug).abs].max
  max_vapor = [max_vapor, (made-back-pockets-vent).abs, (steam-vent).abs].max
  max_marker = [max_marker, (flow[frame].last*1e6-(pockets+steam)).abs].max
  raise "water or heat outside bounds at #{frame}" unless condensed.between?(0,steam+0.001) &&
    bath >= 0 && made >= back && cooling.between?(0,1000) && film>=0
  raise "unexpected event sequence at #{frame}" unless births>=released && released >= collapsed+burst
  raise "gas before contact" if frame<=1170 && (made!=0 || wet!=0 || births!=0)
end
raise "solid energy error #{max_metal} J" if max_metal>0.05
raise "fluid energy error #{max_pool} J" if max_pool>0.05
raise "vapor mass error #{max_vapor} ug" if max_vapor>2
raise "liquid marker mass error #{max_marker} ug" if max_marker>8
last = heat.values.last
if ARGV[1] == "cold"
  raise "cold die produced vapor" unless heat.values.all? { |r| r[4..17].all?(&:zero?) && r[2].zero? }
  raise "cold die left residue" unless ash.values.flatten.all?(&:zero?)
  puts "Control passed. The same trajectory with a 37 °C W caused no boiling or steam."
  exit
end
raise "incomplete boiling cycle" unless last[8] == last[9] && last[9] == last[10]+last[11] &&
  last[10].positive? && last[11].positive? && last[16].positive? && last[17].positive? &&
  heat.values.any? { |r| r[14]>0 }
puts "#{heat.size} thermal snapshots checked. Peak energy errors %.5f J solid and %.5f J bath." % [max_metal,max_pool]
puts "Peak mass errors %.4f µg vapor and %.4f µg liquid markers." % [max_vapor,max_marker]
puts "W gave %.2f J to the blood and deposits. Largest sampled local temperature decrease %.2f K." % [last[2],heat.values.map { |r| r[18] }.max]
puts "%.4f mg evaporated, %.4f mg recondensed in the bath, %.4f mg vented." % last[4..6].map { |v| v/1000 }
puts "%d nucleated, %d detached, %d collapsed, %d burst." % last[8..11]
puts "Largest summed moist enthalpy residual %.7f J." % heat.values.map(&:last).max
final = ash.fetch(1499)
puts "Detached %.6f µg, delivered %.6f µg to bath, still aloft %.6f µg." %
  [final[11,3].sum,final[18],final[11,3].sum-final[18]]
puts "Dry deposits %.5f µg, on W organic %.5f, carbon %.5f, ash %.5f, airborne particulate %.5f and gas %.5f µg." %
  final.values_at(10,0,1,2,8,9)
puts "Heat from W into residue %.6f J, net chemical release %.6f J." % [final[4]*1e-6,final[7]*1e-6]
puts "Peak sampled airborne condensate %.4f mg." % (heat.values.map { |r| r[14] }.max/1000)
if ARGV[1]
  short = samples(File.readlines(ARGV[1]), "heat")
  common = heat.select { |frame, row| frame < 1400 }
  raise "different snapshot times" unless common.keys == short.keys
  common.each do |frame,row|
    compare = short.fetch(frame)
    raise "incomplete intro heat trace" unless compare.size == row.size
    row.each_with_index do |v,j|
      # Film plumes occupy append slots. Their float reductions over
      # vapor, condensate and enthalpy residual vary with summation order.
      # Flight, flux and wall traces are separately checked bit for bit.
      tolerance = [13,14,19].include?(j) ? v.abs*1e-6 : 0.0
      raise "different heat solution on frame #{frame}, column #{j}" unless (v-compare[j]).abs<=tolerance
    end
  end
  puts "Intro and film agree on all #{common.size} common heat measurements."
end
