# frozen_string_literal: true

# Exercise the full linked user path. Include cases just outside the accepted
# residual range, the 31-bit cutoff and four separate estimate corrections.
require "open3"

dir = ARGV.fetch(0)
random = Random.new(265)
counts = Hash.new(0)
tests = []
[2, 3, 4, 9, 16, 64, 256].each do |size|
  unit = 1 << ((size - 1) * 64)
  hi = (1 << 64) - 1
  [0x7fffffff, 0x80000000, 0x80000001, 0xffffffff, 1 << 40, 1 << 63, hi].each do |top|
    [1, random.rand(1...unit), unit - 1].each do |fraction|
      b = top * unit + fraction
      max = ((unit << 64) - 1) / b
      q = [1, max - 1].max
      boundary = [q * b - 1, q * b, q * b + 1, (q + 1) * b - 1]
      tests << [b, boundary]
      next if top == hi

      r = [0, 1, 2, 3, top - 5, top - 4, top - 3, top - 1]
      r.each_slice(4) do |window|
        tests << [b, window.map { |x| ((hi / top - 1) * top + x) * unit + random.rand(unit) }]
      end
      tests << [b, Array.new(4) { random.rand(unit...(unit << 64)) }]
    end
  end
end

tests.each do |y, xs|
  unit = 1 << ((y.bit_length - 1) / 64 * 64)
  top = y / unit
  next if top < (1 << 31)

  xs.each do |x|
    guess = x / unit / top
    high = x / unit - guess * top - ((guess * ((y % unit) / (unit >> 64))) >> 64)
    counts[high.negative? ? (-high + top - 1) / top : 0] += 1
  end
end
raise counts.inspect unless counts.keys.sort == (0..4).to_a

%w[w llvm].each do |backend|
  exe = File.join(dir, backend)
  tests.each do |y, xs|
    stdout, status = Open3.capture2(exe, "div", "4", y.to_s, *xs.map(&:to_s))
    values = stdout.lines.first(4).map { |s| Integer(s) }
    raise [backend, y, xs].inspect unless status.success? && values == xs.map { |x| x / y }
  end
  puts "#{backend} matched Ruby on #{tests.length * 4} full quotients"
end
puts "Corrections above the cutoff #{counts.sort.to_h}"
