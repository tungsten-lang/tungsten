# frozen_string_literal: true

# Run the fixed and cycling divisor binaries with four independent
# inputs. Verify every word, including normalization and fold tails.
require "open3"

root = File.expand_path("../../../build/blood", __dir__)
rng = Random.new(2412)
count = 0
[7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 256, 257].each do |n|
  limit = 1 << (n * 64)
  [2, 17, 32, 33, 47, 48, 49, 57, 62, 63, 64].each do |bits|
    base = 1 << (bits - 1)
    ys = [base + 1, base * 2 - 1, base + rng.rand(base) | 1, base]
    [false, true].each do |cycle|
      ds = cycle ? ys : Array.new(4, ys.first)
      xs = [limit - 1, limit - limit % ds[1] - 1, limit / 2 + rng.rand(limit / 2), limit / 2]
      args = cycle ? [0, *xs, *ds] : [ds.first, *xs]
      %w[div rem].each do |op|
        expected = xs.zip(ds).map { |x, d| (op == "div" ? x / d : x % d).to_s }
        %w[w llvm].each do |exe|
          path = [root, ("divisors" if cycle), exe].compact.join("/")
          out, status = Open3.capture2(path, op, "4", *args.map(&:to_s))
          unless status.success? && out.lines(chomp: true).take(4) == expected
            raise "#{path} #{op} limbs=#{n} bits=#{bits} cycle=#{cycle}"
          end
          count += 4
        end
      end
    end
  end
end
puts "#{count} full single-word quotients and remainders match Ruby"
