# frozen_string_literal: true

# Compare all quotient digits from match.w with Ruby. Exercise normalization
# on each side of the TLS scratch limit, including exact boundaries where
# a tentative quotient can need correction.
require "open3"

dir = ARGV.fetch(0)
rng = Random.new(1_024_512)
cases = [*(3..17), 31, 64, 65, 128].flat_map do |words|
  unit = 1 << (64 * words)
  [1, 2, 31, 63, 64].map do |high_bits|
    top = unit >> (65 - high_bits)
    divisor = top | rng.rand(top) | 1
    multiple = divisor * (unit - 1)
    inputs = [multiple - 1, multiple, multiple + 1, unit * unit - 1]
    [divisor, inputs]
  end
end

%w[w llvm].each do |backend|
  exe = File.join(dir, backend)
  cases.each do |divisor, inputs|
    result, status = Open3.capture2(exe, "div", "4", divisor.to_s, *inputs.map(&:to_s))
    raise exe unless status.success?

    lines = result.lines(chomp: true)
    check = Integer(lines.pop.split.fetch(1))
    expected = inputs.map { |a| a / divisor }
    raise "#{backend} divisor #{divisor}" unless lines == expected.map(&:to_s)
    raise "#{backend} checksum" unless check == expected.sum { |x| x & 0xffffff }
  end
  puts "#{backend} matched #{cases.size * 4} full quotients"
end
