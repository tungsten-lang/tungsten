# frozen_string_literal: true

# Run the three Clang XOR widths or the Cinder fill / cold increment cases.
require "csv"
require "open3"

suite = ARGV.shift
runs = { "xor" => 72, "fill" => 96, "seed" => 288 }
abort "Usage: ruby targets.rb xor|fill|seed NAME=BIN NAME=BIN [...]" unless runs.key?(suite)
programs = ARGV.to_h { |arg| arg.split("=", 2) }
abort "Expected two to five named programs" unless (2..5).cover?(programs.size)
names = programs.keys
orders = names.permutation.to_a
rng = Random.new({ "xor" => 427, "fill" => 930, "seed" => 909 }.fetch(suite))
rounds = Integer(ENV.fetch("ROUNDS", runs.fetch(suite)))
raise "positive round count required" unless rounds.positive?

def measure(binary, args, expected)
  out, status = Open3.capture2([binary, "probe"], *args.map(&:to_s))
  ns, checksum = out.split.map { |value| Integer(value) }
  raise "wrong result from #{binary} for #{args.inspect}" unless status.success? && checksum == expected && ns.positive?

  ns
end

case suite
when "xor"
  puts CSV.generate_line(%w[round case iterations order checksum] + names)
  cases = [256, 1024, 4096].map do |bits|
    r = Random.new(107 + bits)
    high = 1 << (bits - 2)
    xs = Array.new(4) { 3 * high | r.rand(high) }
    y = 2 * high | r.rand(high) | 1
    count = 1_200_000
    expected = xs.sum { |x| (x ^ y) & 0xffffff } * (count / 4)
    ["xor-#{bits}", ["xor", count, y, *xs], expected]
  end
when "fill"
  puts CSV.generate_line(%w[bytes round iterations order checksum] + names)
  cases = [[64, 100_000], [4096, 80_000], [400_000, 1200]].map { |width, n| [width, [width, n], width * n] }
when "seed"
  puts CSV.generate_line(%w[round trips order] + names)
  cases = [0, 500_000].map { |n| [n, ["increment", n, 131, "a"], (1 << 4096) + n] }
end

rounds.times do |i|
  orders.shuffle!(random: rng) if suite != "seed" && (i % orders.size).zero?
  cases.shuffle(random: rng).each do |key, args, expected|
    # For cold launches choose an independent random order for each trip count.
    order = suite == "seed" ? names.shuffle(random: rng) : orders.fetch(i % orders.size)
    times = order.to_h { |name| [name, measure(programs.fetch(name), args, expected)] }
    fields = case suite
             when "xor" then [i + 1, key, args[1], order.join("/"), expected]
             when "fill" then [key, i + 1, args[1], order.join("/"), expected]
             when "seed" then [i + 1, key, order.map { |name| names.index(name) }.join("/")]
             end
    puts CSV.generate_line(fields + times.values_at(*names))
  end
end
