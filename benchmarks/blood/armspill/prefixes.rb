# frozen_string_literal: true

# Vary the four numerators and divisor between samples. Keep the same
# operands and operation count across both generations and backends.
require "csv"
require "open3"

abort "Pass previous and current release directories" unless ARGV.size == 2
bins = %w[old_ns old_llvm_ns w_ns llvm_ns].zip(ARGV.product(%w[w llvm]).map { |p| File.join(*p) }).to_h
orders = bins.keys.permutation.to_a
rng = Random.new(29_122_026)
n = 1_600_000
puts CSV.generate_line(%w[case round order iterations seed corrections] + bins.keys + ["checksum"])
48.times do |i|
  orders.shuffle!(random: rng) if (i % orders.size).zero?
  order = orders.fetch(i % orders.size)
  [256, 1024, 4096, 16_384].shuffle(random: rng).each do |bits|
    seed = rng.rand(1 << 32)
    sample = Random.new(seed)
    xs = Array.new(4) { (3 << (bits - 2)) | sample.rand(1 << (bits - 2)) }
    y = (2 << (bits - 34)) | sample.rand(1 << (bits - 34)) | 1
    expected = xs.map { |x| x / y }
    unit = 1 << (bits - 64)
    correction = xs.zip(expected).map { |x, q| x / unit / (y / unit) - q }
    args = [y, *xs].map(&:to_s)
    sum = expected.sum { |q| q & 0xffffff } * (n / 4)
    times = order.to_h do |key|
      output, status = Open3.capture2([bins.fetch(key), "quotient"], "div", n.to_s, *args)
      ns, check = output.split.map { |s| Integer(s) }
      raise [key, bits, seed].inspect unless status.success? && ns.positive? && check == sum

      [key, ns]
    end
    puts CSV.generate_line(["div-#{bits}-#{bits - 32}", i + 1, order.join("/"), n, seed,
                            correction.join("/"), *times.values_at(*bins.keys), sum])
  end
end
