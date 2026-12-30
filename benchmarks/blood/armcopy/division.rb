# frozen_string_literal: true

# Compare the three Cinder builds in each round. This avoids the iteration
# cap needed by the allocation-heavy Blood driver on the large operands.
require "csv"
require "open3"

abort "Pass armfront, armspill, and current release directories" unless ARGV.size == 3
bins = %w[armfront armspill current].zip(ARGV.map { |folder| File.join(folder, "w") }).to_h
runs = [[1024, 512, 160_000], [16_384, 16_352, 3_000_000]]
orders = bins.keys.permutation.to_a
rng = Random.new(20261229)
$stdout.sync = true
puts CSV.generate_line(["case", "round", "order", "iterations", *bins.keys, "checksum"])
runs.each do |bits, width, n|
  data = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | data.rand(1 << (bits - 2)) }
  y = (2 << (width - 2)) | data.rand(1 << (width - 2)) | 1
  expected = xs.map { |x| x / y }
  args = [y, *xs].map(&:to_s)
  invoke = lambda do |key, count|
    text, status = Open3.capture2([bins.fetch(key), "quotient"], "div", count.to_s, *args)
    lines = text.lines(chomp: true)
    ns, checksum = lines.pop.split.map { |x| Integer(x) }
    raise key unless status.success? && checksum == expected.sum { |q| q & 0xffffff } * (count / 4)
    raise key if count == 4 && lines != expected.map(&:to_s)

    [ns, checksum]
  end
  bins.each_key { |key| invoke.call(key, 4) }
  120.times do |i|
    orders.shuffle!(random: rng) if (i % 6).zero?
    order = orders[i % 6]
    times = order.to_h { |key| [key, invoke.call(key, n)] }
    puts CSV.generate_line(["div-#{bits}-#{width}", i + 1, order.join("/"), n,
                            *bins.keys.map { |key| times.fetch(key).first }, times.fetch("current").last])
  end
end
