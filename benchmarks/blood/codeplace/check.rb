# frozen_string_literal: true

# Exercise the suite programs in full-result mode. Compare every word
# with Ruby, including late calls with a warmed divisor or power table.
require "open3"

root = ARGV.fetch(0, File.expand_path("../../../build/blood", __dir__))
rng = Random.new(88_213)
inputs = []
random = ->(words) { (1 << (64 * words - 1)) | rng.rand(1 << (64 * words - 1)) }
8.times do
  [15, 16, 17].each do |n|
    mask = random.call(n)
    xs = [mask ^ 1, mask ^ (1 << rng.rand(64 * n - 1)), random.call(n), mask]
    inputs << ["xor", mask, xs, xs.map { |x| x ^ mask }]
  end
  [511, 512, 513, 640, 767, 768].each do |n|
    d = random.call(n) | 1
    xs = Array.new(4) { random.call(2 * n) }
    inputs << ["rem", d, xs, xs.map { |x| x % d }]
  end
  [16, 31, 32, 63, 64, 126, 127, 128, 1023, 1024, 1025, 2047, 2048, 2049].each do |n|
    xs = Array.new(4) { random.call(n) }
    inputs << ["format", 1, xs, xs]
  end
end
programs = ARGV.size > 1 ? ARGV.drop(1) : %w[w llvm]
programs.each do |program|
  inputs.each_with_index do |(op, b, xs, expected), i|
    out, status = Open3.capture2(File.join(root, program), op, "4", b.to_s, *xs.map(&:to_s))
    lines = out.lines(chomp: true)
    raise "#{program} #{op} batch #{i} failed" unless status.success? && lines.size == 5
    raise "#{program} #{op} batch #{i} differs from Ruby" unless lines.take(4) == expected.map(&:to_s)
  end
  puts "#{program} matched Ruby on #{inputs.size * 4} full results"
end
