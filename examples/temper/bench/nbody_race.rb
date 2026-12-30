# Rerun only the two N-body columns. Preserve the original complete race.
require_relative "race"
# Use the release binaries from build.sh. Check short paths as well as
# the timed steps, including initial conditions and a single update.
[0, 1, 2, 10, 100, 10_000, 500_000, 1_000_000, 5_000_000].each do |n|
  outputs = %w[base w blood].map { |v| measure(["work/nbody-#{v}",n.to_s],capture: true) }
  abort "N-body energy mismatch after #{n} steps" unless outputs.uniq.one?
end
puts "All nine N-body energy pairs agree"
exit if ARGV.include?("--check")
results = [500_000, 5_000_000].to_h do |n|
  cmd = %w[c base w blood o3].to_h { |v| [v,["work/nbody-#{v}",n.to_s]] }
  ["nbody-#{n}",race(cmd,9)]
end
File.write("capture/nbody.json",JSON.pretty_generate(results)+"\n")
