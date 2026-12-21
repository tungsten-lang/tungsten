#!/usr/bin/env ruby
# Analyze four rounds of the same release flight. Check every frame's
# residency and geometry before comparing clocks from different runs.
dir = ARGV.fetch(0)
modes = %w[separate reread pooled]
modes.unshift("base") if File.exist?("#{dir}/base-1.log")
expected = [63, 383, 767].product(%w[Cold Hold Turn Jump Return]).flat_map do |count, leg|
  Array.new(leg == "Cold" ? 1 : 80) { |i| [count, leg, i] }
end

def median(values)
  values.sort[(values.length - 1) / 2]
end

def ms(values)
  format("%.3f", median(values))
end

ref = nil
loads = {}
groups = {}
modes.each do |mode|
  all = []
  1.upto(4) do |round|
    lines = File.readlines("#{dir}/#{mode}-#{round}.log", chomp: true)
    abort "Incomplete #{mode} #{round}" unless lines.last == "PASS 963 updates"
    pools = lines.grep(/^Pool /).to_h do |line|
      _, count, capacity, bytes, = line.split
      abort "Unexpected capacity" unless count == capacity
      [Integer(count), Integer(bytes)]
    end
    abort "Pool changed" if loads[mode] && loads[mode] != pools
    loads[mode] = pools
    rows = lines.grep(/^(Cold|Hold|Turn|Jump|Return) /).map do |line|
      leg, count, frame, *fields = line.split
      samples = fields.each_with_index.map { |v, j| j < 4 || j >= 13 ? Float(v) : Integer(v) }
      abort "Unexpected fields" unless samples.size == (mode == "base" ? 11 : 15)
      abort "Invalid sample" unless samples.all? { |v| v.finite? && v >= 0 }
      samples.concat([0, 0, 0, 0]) if mode == "base"
      abort "Capacity exceeded" if samples[10] > pools.fetch(Integer(count))
      abort "Frame budget" if leg != "Cold" && samples[4] + samples[11] > 12
      [[Integer(count), leg, Integer(frame)], samples]
    end
    abort "Frame sequence" unless rows.map(&:first) == expected
    # Each hit replaces one read and must account for the same bytes.
    fingerprints = rows.map { |_, s| [s[4]+s[11], s[5]+s[12], *s[6..10]] }
    ref ||= fingerprints
    abort "Residency changed in #{mode} #{round}" unless fingerprints == ref
    all.concat(rows)
  end
  groups[mode] = all.group_by { |key, _| key.first }
end

puts "Mesh flight / four rounds at a 1920 x 1080 projection"
puts "Times are lower medians in ms. P95 uses the nearest rank. No frame drawing."
puts "Separate uses per-page updates. Reread disables retained-page reuse. Pooled uses both optimizations."
puts "Base uses the earlier renderer." if modes.include?("base")
puts "slots mode pool_bytes cold hold turn jump_p95 cut_hold read_cold write_cold hits_per_route avoided_bytes"
[63, 383, 767].each do |count|
  modes.each do |mode|
    rows = groups[mode].fetch(count)
    leg = rows.group_by { |key, _| key[1] }
    col = ->(name, i) { leg.fetch(name).map { |_, s| s[i] } }
    cold = ms(col.call("Cold", 0))
    jumps = col.call("Jump", 0) + col.call("Return", 0)
    tail = format("%.3f", jumps.sort[(0.95*jumps.size).ceil - 1])
    split = mode == "base" ? ["-", "-"] : [ms(col.call("Cold", 13)), ms(col.call("Cold", 14))]
    puts [count, mode, loads[mode][count], cold, ms(col.call("Hold", 0)), ms(col.call("Turn", 0)),
      tail, ms(col.call("Hold", 3)), *split, rows.sum { |_, s| s[11] } / 4,
      rows.sum { |_, s| s[12] } / 4].join(" ")
  end
end
puts "PASS #{modes.size * 4 * expected.size} samples with identical page demand, pending counts, evictions, triangles and live payload bytes"
