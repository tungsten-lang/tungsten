# frozen_string_literal: true

# Four iterations print all result words. Check both sides of recursive
# splits, the two-limb tail, and the parallel product and square cutoffs.
require "open3"

root = File.expand_path("../../../build/blood", __dir__)
rng = Random.new(2301)
count = 0
[10, 15, 16, 17, 18, 19, 20, 21, 25, 26, 35, 36, 37, 47, 48, 49,
 511, 512, 513, 639, 640, 641, 1023, 1024, 1025].each do |limbs|
  bits = limbs * 64
  top = 1 << bits
  y = top / 2 + rng.rand(top / 2)
  xs = Array.new(2) { top / 2 + rng.rand(top / 2) } + [top - 1, top / 2 + (1 << (bits / 2)) - 1]
  %w[mul square].each do |op|
    expected = xs.map { |x| (x * (op == "mul" ? y : x)).to_s }
    %w[w llvm b].each do |program|
      out, status = Open3.capture2("#{root}/#{program}", op, "4", y.to_s, *xs.map(&:to_s))
      results = out.lines(chomp: true)
      results.pop # elapsed time and checksum
      raise "#{program} #{op} #{bits} bits" unless status.success? && results == expected
      count += expected.size
    end
  end
end
puts "#{count} full-value products and squares match Ruby"
