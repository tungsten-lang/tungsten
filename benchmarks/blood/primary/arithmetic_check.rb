# frozen_string_literal: true

# Compare every printed digit of four independent results. Run this after
# building the two Tungsten backends with benchmarks/blood/build.rb.
require "open3"

root = File.expand_path("../../../build/blood", __dir__)
rng = Random.new(455)
magnitude = ->(bits) { (1 << (bits - 1)) | rng.rand(1 << (bits - 1)) }
count = 0

check = lambda do |op, xs, b|
  expected = xs.map { |x| (op == "mul" ? x * b : x**5).to_s }
  %w[w llvm].each do |exe|
    out, status = Open3.capture2(File.join(root, exe), op, "4", b.to_s, *xs.map(&:to_s))
    raise "#{exe} #{op} failed for #{xs.first.bit_length} by #{b.bit_length}" unless status.success?
    raise "#{exe} #{op} incorrect full result for #{xs} and #{b}" unless out.lines(chomp: true).first(4) == expected
  end
  count += xs.size
end

[4, 5, 7, 8, 15, 16, 17, 23, 24, 25, 31, 32, 33, 63, 64, 65, 127, 128, 129, 511, 512, 513].each do |words|
  bits = words * 64
  left = [magnitude[bits], -magnitude[bits], (1 << bits) - 1, 1 << (bits - 1)]
  short = [magnitude[256], -magnitude[256], (1 << 256) - 1, (1 << 192) + 1]
  check.call("mul", left, short.first)
  check.call("mul", short, left[1])
  check.call("mul", left, -magnitude[bits])
end
[193, 201, 224, 239, 255, 256].each do |bits|
  check.call("pow5", [magnitude[bits], -magnitude[bits], (1 << bits) - 1, -(1 << (bits - 1))], 1)
end
puts "#{count} exact products and powers matched Ruby on each backend"
