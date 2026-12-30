# frozen_string_literal: true

require "csv"
require "open3"

# Compare a trial that preserves the input atom boundary with the
# same release using function-relative alignment. Check every result.
relative, previous, aligned = ARGV
abort "specify relative, armpath and aligned release directories" unless aligned
rng = Random.new(2718)
n = 2_000_000
seeds = [91, 7429, 31_337, 818_281]
values = [17, 233, 47, 313, 7, 199, 139, 83]
sparse = Array.new(64, 83)
[0, 7, 12, 23, 37, 45, 61].each_with_index { |key, i| sparse[key] = values[i] }
suites = [4, 15, 25].product(%w[sparse dense])
oracles = suites.product(seeds).to_h do |(shift, kind), seed|
  table = kind == "sparse" ? sparse : values
  x = seed
  n.times { x = (x * 1_664_525 + table[(x >> shift) & (table.size - 1)]) & 0x7fffffff }
  [[shift, kind, seed], x]
end
orders = %w[relative armpath aligned clang].permutation.to_a
puts "case,round,order,iterations,checksum,relative,armpath,aligned,clang,seed"
96.times do |i|
  orders.shuffle!(random: rng) if (i % orders.size).zero?
  order = orders.fetch(i % orders.size)
  suites.shuffle(random: rng).each do |shift, kind|
    next if kind == "dense" && i >= 48
    suite = shift == 15 ? "flow" : "flow-#{shift}"
    paths = {
      "relative" => "#{relative}/#{suite}/cinder", "armpath" => "#{previous}/#{suite}/cinder",
      "aligned" => "#{aligned}/#{suite}/cinder", "clang" => "#{aligned}/#{suite}/clang"
    }
    seed = seeds.fetch(i % seeds.size)
    answer = oracles.fetch([shift, kind, seed])
    samples = order.to_h do |name|
      out, ok = Open3.capture2([paths.fetch(name), "switch"], kind, n.to_s, seed.to_s)
      ns, checksum = out.split.map { |field| Integer(field) }
      raise out unless ok.success? && ns.positive? && checksum == answer
      [name, ns]
    end
    puts CSV.generate_line(["#{kind}-#{shift}", i + 1, order.join("/"), n, answer, *samples.values_at(*paths.keys), seed])
  end
end
