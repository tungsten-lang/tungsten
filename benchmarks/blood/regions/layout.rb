# frozen_string_literal: true

# Hold argv[0] length, operands and iteration count fixed within pairs.
# Vary only ignored environment padding across pairs. This perturbs
# process layout without recompiling either executable.
require "open3"

programs = ARGV
abort "usage: layout.rb earlier previous current" unless programs.size == 3
bits = Integer(ENV.fetch("BITS", 1280))
op = ENV.fetch("OP", "mul")
top = bits - 2
rng = Random.new(107 + bits)
xs = Array.new(4) { (3 << top) | rng.rand(1 << top) }
y = (2 << top) | rng.rand(1 << top) | 1
n = op == "mul" ? 220_668 : 1_000_000
expected = xs.sum do |x|
  value = case op
          when "mul" then x * y
          when "add" then x + y
          when "shl" then x << 13
          when "square" then x * x
          else abort "OP must be mul, add, shl or square"
          end
  value & 0xffffff
end * (n / 4)
puts "case,round,padding,iterations,pre_ns,old_ns,w_ns,checksum"
(0..12).each do |round|
  [0, 16, 32, 48, 64, 80, 96, 112].shuffle(random: rng).each do |pad|
    order = [0, 1, 2].rotate(round)
    order.reverse! if (round / 3).odd?
    times = order.to_h do |i|
      out, status = Open3.capture2({ "PADDING" => "x" * pad }, [programs[i], "product"], op, n.to_s,
                                   y.to_s, *xs.map(&:to_s))
      time, checksum = out.lines.last.split.map(&:to_i)
      raise "incorrect #{op}" unless status.success? && checksum == expected && time.positive?
      [i, time]
    end
    puts ["#{op}-#{bits}-#{bits}", round, pad, n, *times.values_at(0, 1, 2), expected].join(",") if round.positive?
  end
end
