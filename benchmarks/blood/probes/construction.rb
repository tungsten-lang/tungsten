# frozen_string_literal: true

require "open3"

abort "usage: construction.rb OLD NEW" unless ARGV.size == 2
n = 128
expected = n * 4096 + 2048 * n * (n + 1) / 2
puts "case,round,iterations,old_ns,w_ns,checksum"
{ "permuted" => 2, "colliding" => 16_384 }.each do |name, step|
  (0..12).each do |round|
    times = [0, 1].rotate(round).to_h do |i|
      out, status = Open3.capture2(ARGV[i], n.to_s, step.to_s)
      elapsed, checksum = out.split.map(&:to_i)
      raise "#{name} #{i} #{out}" unless status.success? && checksum == expected
      [i, elapsed]
    end
    puts [name, round, n, times[0], times[1], expected].join(",") if round.positive?
  end
end
