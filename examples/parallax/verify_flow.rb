# Independent double-precision reference for the GPU rheology and momentum update.
path = ARGV.fetch(0, "research/timing.txt")
log = File.readlines(path)
def close_enough(label, actual, expected, tolerance)
  return if (actual - expected).abs < tolerance
  abort "#{label} measured #{actual}, expected #{expected} within #{tolerance}"
end
def mu(rate)
  0.00345 + (0.056 - 0.00345) * (1 + (3.313 * rate)**2)**((0.3568 - 1) / 2)
end

i = log.index { |line| line.start_with?("carreau ") } or abort "no Carreau samples"
[0, 1, 10, 100, 1000].each_with_index do |rate, j|
  close_enough("mu at #{rate}/s", Float(log.fetch(i+1+j)), 1000 * mu(rate), 0.00002)
end
u0, u1, observed = log.find { |line| line.start_with?("shear ") }.split.drop(1).map { |v| Float(v) }
dx = 0.00152
dt = 1.0/1800
u = ->(y) { 0.24 * Math.sin(0.37 * (y-25)) }
gradient = ->(y) { (u[y+1]-u[y-1])/(2*dx) }
tau = ->(y) { mu(gradient[y]) * gradient[y] }
change = (tau[29]-tau[27])/(2*dx*1060)*dt
close_enough("u before", u0, u[28], 2e-7)
close_enough("mu inside shear", observed, mu(gradient[28]), 1e-8)
close_enough("shear diffusion", u1-u0, change, 2e-8)
puts "Five viscosity checks passed. Shear test measured Δu = #{u1-u0} m/s, reference #{change} m/s."
rows = log.grep(/^flow [0-9]/).map { |line| line.split.drop(1).map { |v| Float(v) } }
expected = [1051] + (1065..1485).step(15).to_a + [1499]
raise "missed diagnostic" unless rows.map(&:first) == expected
rows.each do |frame, cells, before, after, low, high, top, speed|
  raise "invalid fluid state on frame #{frame}" unless cells > 1e6 &&
    before.finite? && after.between?(0,before) && low >= 3.449 && high <= 56.001 &&
    top.between?(0,350) && speed.between?(0,2.251)
end
fraction = rows.sum { |r| r[3] }/rows.sum { |r| r[2] }
puts "#{rows.size} snapshots, #{((1-fraction)*100).round(2)}% lower mean RMS error against the prescribed expansion after projection."
puts "Highest sampled marker #{rows.map { |r| r[6] }.max.round(2)} mm above the initial level."
# Liquid can regain mass when a vapor pocket collapses below the surface.
vapor = rows.map(&:last)
raise "bad mass history" unless vapor.first.zero? && vapor.last.positive? &&
  vapor.all? { |x| x.finite? && x>=0 }
puts "Net mass removed by phase change #{(vapor.last*1000).round(3)} mg."
if ARGV[1]

  short = File.readlines(ARGV[1]).grep(/^flow [0-9]/)
  common = log.grep(/^flow [0-9]/).take_while { |line| line.split[1].to_i < 1400 }
  raise "different simulation in short cut" unless short == common
  puts "The intro and trailer have identical solver measurements on all #{common.length} common samples."
end
