# frozen_string_literal: true

# Hold the executable and all numeric inputs fixed. Change only the
# length of argv[0] in 16-byte steps across one 16 KiB page on this Mac.
require "csv"
require "open3"

abort "expected previous, before ABI change and current directories" unless ARGV.size == 3
programs = %w[previous before current].zip(ARGV).flat_map do |name, dir|
  %w[llvm w].map { |bin| ["#{name}_#{bin}", File.join(dir, bin)] }
end.to_h

rng = Random.new(107 + 1024)
xs = Array.new(4) { (3 << 1022) | rng.rand(1 << 1022) }
y = (2 << 510) | rng.rand(1 << 510) | 1
args = [y, *xs].map(&:to_s)
answers = xs.map { |x| x / y }
sum = answers.sum { |q| q & 0xffffff }

def sample(exe, len, args, n, sum, answers)
  out, status = Open3.capture2([exe, "a" * len], "div", n.to_s, *args)
  raise exe unless status.success?

  lines = out.lines(chomp: true)
  ns, check = lines.pop.split.map { |x| Integer(x) }
  raise exe if n == 4 && lines != answers.map(&:to_s)
  raise exe unless ns.positive? && check == sum * (n / 4)

  ns
end

programs.each_value { |exe| sample(exe, 16, args, 4, sum, answers) }
n = 32_000
lengths = (4...16_384).step(16).to_a
puts CSV.generate_line(%w[phase bytes order iterations] + programs.keys + %w[checksum])
measure = lambda do |phase, len|
  order = programs.keys.shuffle(random: rng)
  times = order.to_h { |key| [key, sample(programs.fetch(key), len, args, n, sum, answers)] }
  puts CSV.generate_line([phase, len, order.join("/"), n, *times.values_at(*programs.keys), sum * (n / 4)])
  times
end

# Repeat each binary's slowest point and its two neighbors on every
# binary. Keep the complete sweep so isolated scheduling outliers remain visible.
rows = lengths.shuffle(random: rng).to_h { |len| [len, measure.call("scan", len)] }
targets = programs.keys.flat_map do |key|
  peak = rows.max_by { |_, times| times.fetch(key) }.first
  [peak - 16, peak, peak + 16].map { |len| len % 16_384 }
end.uniq
10.times { targets.shuffle(random: rng).each { |len| measure.call("repeat", len) } }
