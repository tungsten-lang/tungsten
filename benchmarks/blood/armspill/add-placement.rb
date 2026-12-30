# frozen_string_literal: true

# Use the same input stream as run.rb and change only the binary path.
require "open3"
require "csv"

names = %w[previous first current loop page nopage]
abort "Pass executable paths in this order #{names.join(', ')}" unless ARGV.size == names.size
programs = names.zip(ARGV).to_h
puts CSV.generate_line(%w[round case order] + names)
rng = Random.new(729)
n = 1_600_000
48.times do |i|
  [["add", 1024, 1024], ["div", 16_384, 16_352]].shuffle(random: rng).each do |op, bits, width|
    random = Random.new(bits + 107)
    xs = Array.new(4) { (3 << (bits - 2)) | random.rand(1 << (bits - 2)) }
    y = (2 << (width - 2)) | random.rand(1 << (width - 2)) | 1
    expected = xs.sum { |x| (op == "add" ? x + y : x / y) & 0xffffff } * (n / 4)
    args = [y, *xs].map(&:to_s)
    order = names.shuffle(random: rng)
    values = order.to_h do |key|
      out, status = Open3.capture2([programs.fetch(key), "probe"], op, n.to_s, *args)
      ns, result = out.split.map { |x| Integer(x) }
      raise [op, key].inspect unless status.success? && result == expected

      [key, ns]
    end
    puts CSV.generate_line([i + 1, op, order.join("/"), *values.values_at(*names)])
  end
end
