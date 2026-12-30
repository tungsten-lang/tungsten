# frozen_string_literal: true

# Hold the operand seed and executable pair fixed. Interleave the two
# calibrated counts, plus the round count used for the development test.
require "open3"

current = File.expand_path("../../../build/blood/w", __dir__)
programs = [File.join(ENV.fetch("BASELINE"), "w"), current]
rng = Random.new(107 + 1280)
xs = Array.new(4) { (3 << 1278) | rng.rand(1 << 1278) }
y = (2 << 1278) | rng.rand(1 << 1278) | 1
sum = xs.sum { |x| (x * y) & 0xffffff }
counts = [91_744, 200_000, 220_668]
puts "case,round,iterations,old_ns,w_ns,checksum"
(0..16).each do |round|
  counts.shuffle(random: rng).each do |n|
    order = [0, 1].rotate(round)
    timings = order.to_h do |index|
      output, status = Open3.capture2(programs[index], "mul", n.to_s, y.to_s, *xs.map(&:to_s))
      ns, checksum = output.lines.last.split.map(&:to_i)
      raise "incorrect product" unless status.success? && ns.positive? && checksum == sum * (n / 4)
      [index, ns]
    end
    puts ["mul-1280-1280", round, n, timings[0], timings[1], sum * (n / 4)].join(",") if round.positive?
  end
end
