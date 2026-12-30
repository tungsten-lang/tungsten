# frozen_string_literal: true

# Check every word of the quotient and remainder against Ruby. Exercise
# the raw estimate, the reciprocal, zero low limbs and almost exact pairs.
require "open3"

root = File.expand_path("../../../build/blood", __dir__)
rng = Random.new(9301)
b = 1 << 64
cut = 1 << 31
count = 0
[2, 3, 4, 7, 16, 64].each do |n|
  base = b**(n - 1)
  [1, 2, cut - 1, cut, cut + 1, 1 << 32, (1 << 63) - 1, 1 << 63, b - 1].each do |lead|
    [0, base - 1, rng.rand(base)].each do |tail|
      y = lead * base + tail
      q = (b * base - 1) / y
      xs = [q * y - 1, q * y, q * y + 1, (b - cut) * base + rng.rand(base)]
      %w[div rem].each do |op|
        expected = xs.map { |x| (op == "div" ? x / y : x % y).to_s }
        %w[w llvm].each do |program|
          out, status = Open3.capture2("#{root}/#{program}", op, "4", y.to_s, *xs.map(&:to_s))
          unless status.success? && out.lines(chomp: true).take(4) == expected
            raise "#{program} #{op} n=#{n} lead=#{lead} tail=#{tail}"
          end
          count += 4
        end
      end
    end
  end
end
puts "#{count} full quotients and remainders match Ruby"
