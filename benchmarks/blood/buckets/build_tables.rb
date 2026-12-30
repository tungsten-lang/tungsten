# frozen_string_literal: true

require "open3"

abort "usage: build_tables.rb OLD NEW" unless ARGV.size == 2
n = 128
puts "case,round,iterations,old_ns,w_ns,checksum"
%w[alias1024 scattered].each_with_index do |name, squared|
  size = squared.zero? ? 5120 : 4096
  expected = n * size + 2048 * n * (n + 1) / 2
  (0..12).each do |round|
    times = [0, 1].rotate(round).to_h do |i|
      out, status = Open3.capture2(ARGV.fetch(i), n.to_s, squared.to_s)
      elapsed, checksum = out.split.map(&:to_i)
      raise "#{name} #{i} #{out}" unless status.success? && checksum == expected && elapsed.positive?
      [i, elapsed]
    end
    puts [name, round, n, times[0], times[1], expected].join(",") if round.positive?
  end
end
