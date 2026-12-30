# frozen_string_literal: true

# Compare the two width dispatches against the previous release and
# the intermediate release with the original, fixed 16-word entry.
# Each directory contains native release executables named w and llvm.
require "csv"
require "open3"

labels = %w[previous fixed inline outlined]
abort "expected four release directories in order" unless ARGV.size == labels.size
programs = labels.zip(ARGV).flat_map do |label, dir|
  { "cinder" => "w", "clang" => "llvm" }.map { |backend, exe| ["#{label}_#{backend}", File.join(dir, exe)] }
end.to_h

# Same four positive inputs as ../run.rb. Check full results before using
# the low 24 bits to verify longer runs.
def inputs(op, bits)
  rng = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | rng.rand(1 << (bits - 2)) }
  y = (2 << (bits - 2)) | rng.rand(1 << (bits - 2)) | 1
  results = xs.map { |x| op == "xor" ? x ^ y : x << 13 }
  [[y, *xs].map(&:to_s), results]
end

def measure(exe, op, args, results, n)
  out, status = Open3.capture2(exe, op, n.to_s, *args)
  raise exe unless status.success?

  lines = out.lines(chomp: true)
  ns, check = lines.pop.split.map { |x| Integer(x) }
  raise "incorrect #{exe} #{op}" if n == 4 && lines != results.map(&:to_s)
  raise "checksum #{exe} #{op}" unless check == results.sum { |x| x & 0xffffff } * (n / 4)

  ns
end

cases = { "xor" => [256, 960, 1024, 1088], "shl" => [256, 1024, 4096] }
        .flat_map { |op, widths| widths.map { |bits| [op, bits, *inputs(op, bits)] } }
rng = Random.new(814)
n = 1_000_000
puts CSV.generate_line(%w[case round order iterations] + programs.keys + %w[checksum])
cases.each do |op, _, args, results|
  programs.each_value { |exe| measure(exe, op, args, results, 4) }
end
3.times do |block|
  base = programs.keys.shuffle(random: rng)
  programs.size.times do |step|
    order = base.rotate(step)
    cases.shuffle(random: rng).each do |op, bits, args, results|
      times = order.to_h { |k| [k, measure(programs.fetch(k), op, args, results, n)] }
      checksum = results.sum { |x| x & 0xffffff } * (n / 4)
      puts CSV.generate_line(["#{op}-#{bits}", block * programs.size + step + 1, order.join("/"), n,
                              *times.values_at(*programs.keys), checksum])
    end
  end
end
