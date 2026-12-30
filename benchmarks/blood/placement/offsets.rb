# frozen_string_literal: true

# Time a family of release programs with different code placement.
# The CSV from the disassembly check identifies the actual loop addresses.
require "open3"
require "csv"

dir = ARGV.fetch(0)
variants = CSV.read(File.join(dir, "windows.csv"), headers: true).group_by { |r| r["kind"] }
rng = Random.new(6719)
seeds = [91, 7429, 31_337, 818_281]
deltas = Array.new(64, 83)
[0, 7, 12, 23, 37, 45, 61].zip([17, 233, 47, 313, 7, 199, 139]) { |k, v| deltas[k] = v }
cases = {}
n = 4_000_000
cases["sparse"] = ["flow", seeds.map do |seed|
  state = seed
  n.times { state = (state * 1_664_525 + deltas[(state >> 15) & 63]) & 2_147_483_647 }
  [["sparse", n, seed], state]
end]
cases["increment"] = ["match", [[["increment", n, 131, "a"], (1 << 4096) + n]]]
[1024, 4096, 16_384].each do |bits|
  random = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | random.rand(1 << (bits - 2)) }
  divisor = (2 << (bits - 34)) | random.rand(1 << (bits - 34)) | 1
  count = 1_200_000
  sum = xs.sum { |x| (x / divisor) & 0xffffff } * (count / 4)
  cases["div-#{bits}"] = ["div", [[["div", count, divisor, *xs], sum]]]
end
puts "case,round,prefix,address,offset,marker,window_instructions,iterations,elapsed_ns"
(0..Integer(ENV.fetch("SAMPLES", 16))).each do |round|
  cases.keys.shuffle(random: rng).each do |key|
    kind, inputs = cases.fetch(key)
    next unless variants.key?(kind)

    args, expected = inputs[round % inputs.length]
    variants.fetch(kind).shuffle(random: rng).each do |entry|
      path = File.join(dir, "#{kind}-#{entry['prefix']}")
      out, status = Open3.capture2(path, *args.map(&:to_s))
      elapsed, answer = out.lines.last.split.map { |num| Integer(num) }
      raise "#{path} #{key} failed" unless status.success? && elapsed.positive? && answer == expected
      next if round.zero?

      puts [key, round, *entry.values_at("prefix", "address", "offset", "marker", "length"), args[1], elapsed].join(",")
    end
  end
  warn "round #{round}"
end
