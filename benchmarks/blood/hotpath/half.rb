# frozen_string_literal: true

# Exercise both uncached inputs and the third and fourth calls on one
# divisor. Compare all digits, including results close to an exact multiple.
require "open3"

root = File.expand_path("../../../build/blood", __dir__)
rng = Random.new(2512)
count = 0
[4, 5, 7, 8, 9, 15, 16, 17, 24, 25, 32, 46, 47, 56, 57, 63, 64, 65, 128, 256, 512].each do |n|
  limit = 1 << (64 * n)
  low = limit >> 1
  [limit - 1, low, low + rng.rand(low), (low >> 1) + 17].each do |d|
    q = (limit * limit - 1) / d - 1
    [0, 1, d - 1, rng.rand(d)].each do |r|
      xs = [limit * limit - 1, limit * low + rng.rand(limit * low), q * d + r, (q - 1) * d + r]
      %w[div rem].each do |op|
        expected = xs.map { |x| (op == "div" ? x / d : x % d).to_s }
        %w[w llvm].each do |exe|
          out, status = Open3.capture2("#{root}/#{exe}", op, "4", d.to_s, *xs.map(&:to_s))
          unless status.success? && out.lines(chomp: true).take(4) == expected
            raise "#{exe} #{op} n=#{n} d=#{d} r=#{r}"
          end
          count += 4
        end
      end
    end
  end
end
puts "#{count} full half-width quotients and remainders match Ruby"
