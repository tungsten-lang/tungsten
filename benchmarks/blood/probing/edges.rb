# frozen_string_literal: true

# Check all output limbs, including the extra top limb on a shift.
# A four-iteration run prints each result before the timing line.
require "open3"

root = File.expand_path("../../../build/blood", __dir__)
rng = Random.new(251225)
checked = 0
check = lambda do |op, y, xs, &oracle|
  expected = xs.map { |x| oracle.call(x).to_s }
  %w[w llvm b].each do |name|
    out, status = Open3.capture2("#{root}/#{name}", op, "4", y.to_s, *xs.map(&:to_s))
    raise "#{name} #{op} at #{xs.first.bit_length} bits" unless status.success? && out.lines(chomp: true).take(4) == expected
    checked += 4
  end
end

word = 1 << 64
[1, (1 << 32) - 1, 1 << 32, 1 << 63, word - 1].each do |high|
  xs = [0, 1, rng.rand(word), word - 1].map { |low| high * word + low }
  check.call("square", xs.last, xs) { |x| x * x }
end
[7, 8, 9, 15, 16, 17, 24, 63, 64, 65, 256, 504, 512, 513].each do |n|
  top = word**n
  xs = [top / word + 1, top / 2 + rng.rand(top / 2), top - 1, top / 2 - 1]
  check.call("shl", xs.last, xs) { |x| x << 13 }
end
[4, 5, 6, 7, 8, 9, 63, 64, 65, 256].each do |n|
  base = word**(n - 1)
  [1 << 31, 1 << 63].each do |lead|
    d = lead * base + rng.rand(base)
    q = (base * word - 1) / d
    xs = [q * d - 1, q * d, q * d + 1, q * d + rng.rand(base * word - q * d)]
    check.call("rem", d, xs) { |x| x % d }
  end
end
puts "#{checked} full squares, shifts and remainders match Ruby"
