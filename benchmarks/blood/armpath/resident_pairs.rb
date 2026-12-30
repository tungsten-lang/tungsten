# frozen_string_literal: true

# Each block runs every program once, then in the opposite order.
# Both appearances contribute to the per-block time, including slow samples.
require "csv"
require "open3"

programs = ARGV.to_h { |arg| arg.split("=", 2) }
abort "Usage: ruby resident_pairs.rb NAME=BIN NAME=BIN [...]" unless (2..4).cover?(programs.size)
names = programs.keys
orders = names.permutation.to_a
rng = Random.new(1356)
width = 400_000
iterations = 3200
rounds = Integer(ENV.fetch("ROUNDS", "240"))
raise "expected complete sets of orders" unless rounds.positive? && (rounds % orders.size).zero?

puts CSV.generate_line(%w[round bytes iterations order checksum] + names)
rounds.times do |i|
  orders.shuffle!(random: rng) if (i % orders.size).zero?
  order = orders.fetch(i % orders.size)
  times = Hash.new(0)
  sequence = order + order.reverse
  sequence.each do |name|
    out, ok = Open3.capture2([programs.fetch(name), "probe"], width.to_s, iterations.to_s)
    ns, sum = out.split.map { |word| Integer(word) }
    raise "invalid fill by #{name}" unless ok.success? && ns.positive? && sum == iterations * width

    times[name] += ns
  end
  puts CSV.generate_line([i + 1, width, iterations * 2, sequence.join("/"), iterations * width * 2,
                          *times.values_at(*names)])
end
