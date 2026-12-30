# frozen_string_literal: true

# Compare three release builds of dispatch/append.rb's single-write program.
# Each rotation covers all six orders. Round zero warms each program.
require "open3"

abort "Usage: ruby inline.rb ORIGINAL SHARED INLINED" unless ARGV.size == 3

orders = (0..2).to_a.permutation.to_a
puts "n,round,order,original,shared,inlined"
(0..120).each do |round|
  order = orders.fetch(round % orders.size)
  [400_000, 4_000_000].rotate(round).each do |n|
    times = order.to_h do |index|
      out, status = Open3.capture2(ARGV.fetch(index), "1", n.to_s)
      ns, sum = out.split.map { |field| Integer(field) }
      raise "Invalid one-byte fill from #{ARGV[index]} for #{n} writes" unless status.success? && ns.positive? && sum == n + 3 * 97

      [index, ns]
    end
    puts [n, round, order.join("/"), *times.values_at(0, 1, 2)].join(",") unless round.zero?
  end
end
