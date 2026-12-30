# frozen_string_literal: true

# Compare ways of passing the remainder state to the quotient worker.
# Hold the launch length fixed away from the two repeatable slow points.
# Each group of eight rounds rotates every executable through each position.
require "csv"
require "open3"

labels = %w[previous eight register current]
abort "expected the previous, eight-argument, pointer-in-register and current builds" unless ARGV.size == labels.size
programs = labels.zip(ARGV).flat_map do |label, dir|
  %w[llvm w].map { |exe| ["#{label}_#{exe}", File.join(dir, exe)] }
end.to_h

rng = Random.new(9982)
puts CSV.generate_line(%w[bits round order iterations] + programs.keys + %w[checksum])
[1024, 4096].each do |bits|
  half = bits / 2
  r = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | r.rand(1 << (bits - 2)) }
  y = (2 << (half - 2)) | r.rand(1 << (half - 2)) | 1
  answers = xs.map { |x| x / y }
  sum = answers.sum { |q| q & 0xffffff }
  args = [y, *xs].map(&:to_s)
  sample = lambda do |key, n|
    exe = programs.fetch(key)
    out, status = Open3.capture2([exe, "x" * 20], "div", n.to_s, *args)
    raise key unless status.success?

    lines = out.lines(chomp: true)
    elapsed, check = lines.pop.split.map { |x| Integer(x) }
    raise key if n == 4 && lines != answers.map(&:to_s)
    raise key unless elapsed.positive? && check == sum * (n / 4)

    elapsed
  end

  n = bits == 1024 ? 80_000 : 28_000
  order = programs.keys
  order.each { |key| sample.call(key, 4) }
  (programs.size * 20).times do |i|
    order = (i % programs.size).zero? ? order.shuffle(random: rng) : order.rotate
    values = order.to_h { |key| [key, sample.call(key, n)] }
    puts CSV.generate_line([bits, i + 1, order.join("/"), n, *values.values_at(*programs.keys), sum * (n / 4)])
  end
  STDOUT.flush
end
