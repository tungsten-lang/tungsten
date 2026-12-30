# frozen_string_literal: true

# Compare the same matched kernels across arbitrary release executables.
require "csv"
require "open3"

allocator = ARGV.delete("--allocator")
xor_only = ARGV.delete("--xor")
abort "Choose one comparison" if allocator && xor_only
programs = ARGV.to_h { |arg| arg.split("=", 2) }
abort "Pass two to five name=path arguments" unless (2..5).cover?(programs.length)
count = Integer(ENV.fetch("COUNT", "1200000"))
raise "COUNT must be a positive multiple of four" unless count.positive? && (count % 4).zero?
rng = Random.new(427)
matrix = [["mul", 128], ["mul", 256], ["sub", 256]]
xors = [["xor", 256], ["xor", 1024], ["xor", 4096]]
if allocator
  matrix += [["add", 1024], ["square", 128], ["square", 256], ["shl", 256], ["shl", 1024],
             ["sub", 4096], ["div", 16_384, 16_352]] + xors
elsif xor_only
  matrix = xors
end
cases = matrix.map do |op, bits, divisor|
  r = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | r.rand(1 << (bits - 2)) }
  width = divisor || bits
  y = (2 << (width - 2)) | r.rand(1 << (width - 2)) | 1
  expected = xs.sum do |x|
    z = case op
        when "add" then x + y
        when "sub" then x - y
        when "mul" then x * y
        when "square" then x * x
        when "div" then x / y
        when "shl" then x << 13
        when "xor" then x ^ y
        end
    z & 0xffffff
  end
  [[op, bits, divisor].compact.join("-"), [op, count, y, *xs], expected * (count / 4)]
end
cases << ["scan", ["scan", 1500, 131, "a"], 1500 * 65536 * 65535 / 2] unless allocator || xor_only
puts CSV.generate_line(%w[round case iterations order checksum] + programs.keys)
orders = programs.keys.permutation.to_a
Integer(ENV.fetch("ROUNDS", "72")).times do |i|
  orders.shuffle!(random: rng) if (i % orders.size).zero?
  order = orders.fetch(i % orders.size)
  cases.shuffle(random: rng).each do |label, args, expected|
    times = order.to_h do |name|
      out, ok = Open3.capture2([programs.fetch(name), "probe"], *args.map(&:to_s))
      ns, check = out.split.map { |x| Integer(x) }
      raise [label, name, out[0, 80]].inspect unless ok.success? && check == expected && ns.positive?
      [name, ns]
    end
    puts CSV.generate_line([i + 1, label, args[1], order.join("/"), expected, *times.values_at(*programs.keys)])
  end
end
