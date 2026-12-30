# frozen_string_literal: true

# Compare full values before the timed loops reduce them to checksums.
require "open3"

root = File.expand_path("../../../build/blood", __dir__)
rng = Random.new(25_122_026)
checked = 0
check = lambda do |op, y, xs, &oracle|
  expected = xs.map { |x| oracle.call(x).to_s }
  %w[w llvm b].each do |name|
    out, status = Open3.capture2("#{root}/#{name}", op, "4", y.to_s, *xs.map(&:to_s))
    raise "#{name} #{op} at #{y.bit_length}" unless status.success? && out.lines(chomp: true).first(4) == expected

    checked += 4
  end
end

# Exercise all peel lengths, in particular the odd four-word entry.
# A carry propagates through complementary words, a borrow through
# equal words. Include both outcomes for the last flag and the trim.
((25..40).to_a + [5, 9, 15, 23, 24, 63, 64, 65, 127, 128, 129, 256, 1024]).each do |n|
  limit = 1 << (64 * n)
  high = limit / 2
  y = high - 1
  check.call("add", y, [high, high + 1, high + 2, limit - 1]) { |x| x + y }
  y = high + 1
  check.call("sub", y, [high, y, high + high / 2, limit - 1]) { |x| x - y }
  y = high + rng.rand(high)
  xs = Array.new(4) { high + rng.rand(high) }
  check.call("add", y, xs) { |x| x + y }
  check.call("sub", y, xs) { |x| x - y }
end

# Probe the two strict top-word bounds with both outcomes of a
# low-word comparison. Include a long borrow producing immediate one.
[2, 3, 5, 25, 31, 32, 63, 64, 65, 128, 256].each do |n|
  unit = 1 << (64 * (n - 1))
  [1, 2, 1 << 62, (1 << 63) - 1, 1 << 63].each do |top|
    y = (top + 1) * unit - 1
    [y - 1, 2 * y - 1].each do |x|
      xs = [x, x + 1, x + 2, x + unit]
      check.call("rem", y, xs) { |v| v % y }
      check.call("div", y, xs) { |v| v / y }
    end
  end
end
puts "#{checked} complete add, subtract, quotient and remainder results match Ruby"
