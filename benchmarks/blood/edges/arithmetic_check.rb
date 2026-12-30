# frozen_string_literal: true

# The benchmark executables print all four complete values when n == 4.
# Check those values independently of the low-word timing checksum.
require "open3"

def check(exe, op, examples)
  examples.each_slice(4) do |group|
    group << group.first while group.size < 4
    out, err, status = Open3.capture3(exe, op, "4", "1", *group.map(&:first))
    raise "#{exe} #{op} failed #{err}" unless status.success?

    actual = out.lines(chomp: true)
    expected = group.map { |_, value| value.to_s }
    raise "#{exe} #{op} wrong result for #{group.map(&:first)}" unless actual.take(4) == expected
    checksum = group.sum { |_, value| value & 0xffffff }
    raise "#{exe} #{op} wrong checksum" unless Integer(actual.fetch(4).split.fetch(1)) == checksum
  end
  puts "#{File.basename(exe)} #{op} passed #{examples.size} full-value checks"
end

random = Random.new(5731)
widths = (1..110).to_a + [255, 307, 308, 309, 310, 608, 1215, 1216, 1217, 2432, 2433, 5100]
decimals = widths.flat_map do |width|
  digits = random.rand(10**(width - 1)...10**width).to_s
  [[digits, Integer(digits)], [" \t-000#{digits}x39", -Integer(digits)], ["+" + "9" * width, 10**width - 1]]
end
# Vary the first invalid byte across both validation words and their overlap.
(0..47).each do |n|
  decimals << ["7" * n + "_" + "1" * (48 - n), ("7" * n).to_i]
  decimals << ["6" * n + "/" + "0" * (48 - n), ("6" * n).to_i]
end
[1216, 2432, 4864].each do |gap|
  decimals << ["1" + "0" * gap, 10**gap]
  decimals << ["7" + "0" * gap + "53", 7 * 10**(gap + 2) + 53]
end
shifts = [191, 192, 193, 194, 241, 242, 243, 244, 254, 255, 256, 257, 320].flat_map do |bits|
  values = [1 << (bits - 1), (1 << bits) - 1] + Array.new(6) { random.rand(1 << (bits - 1)...1 << bits) }
  values.flat_map { |v| [v, -v] }.map { |v| [v.to_s, v << 13] }
end
programs = ARGV.empty? ? %w[w llvm].map { |name| File.expand_path("../../../build/blood/#{name}", __dir__) } : ARGV
programs.each do |exe|
  check(exe, "parse", decimals)
  check(exe, "shl", shifts)
end
