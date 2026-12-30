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

# Exercise every remainder modulo 32, the half-block entry and the
# general overlapping loop. Include cancellation down to a single bit.
((8..65).to_a + [127, 128, 129, 256, 1023, 1024, 1025]).each do |n|
  top = 1 << (64 * n - 1)
  y = top + rng.rand(top)
  xs = [y, y ^ 1, top / 2 + rng.rand(top / 2), top + rng.rand(top)]
  check.call("xor", y, xs) { |x| x ^ y }
end

# Keep the low word on both sides of a borrow. Test the upper and
# lower bounds for quotient one and the adjacent quotient two.
word = 1 << 64
[2, 3, 4, 8, 63, 64, 65].each do |n|
  place = word**(n - 1)
  [1, 2, (1 << 31) - 1, 1 << 31, (1 << 63) - 1, 1 << 63].each do |high|
    y = high * place + rng.rand(1...place)
    xs = [y - 1, y, y + place, 2 * y - 1]
    check.call("rem", y, xs) { |x| x % y }
    check.call("div", y, xs) { |x| x / y }
  end
end
puts "#{checked} complete XOR, quotient and remainder results match Ruby"
