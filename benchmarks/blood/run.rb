# frozen_string_literal: true

require "open3"

DIVISORS = ENV["DIVISORS"] == "1"
DIR = File.expand_path(DIVISORS ? "../../build/blood/divisors" : "../../build/blood", __dir__)
RUNS = Integer(ENV.fetch("RUNS", 12))
TARGET = Float(ENV.fetch("MS", 15)) * 1_000_000
BASE = ENV["BASELINE"]
# Pair both backends before and after a runtime change. The usual
# four-program comparison keeps its original order and CSV schema.
BASELINE_LLVM = ENV["BASELINE_LLVM"] == "1"
abort "BASELINE_LLVM needs BASELINE" if BASELINE_LLVM && !BASE
PROGRAMS = %w[w llvm b]
PROGRAMS << "old" if BASE
PROGRAMS << "old_llvm" if BASELINE_LLVM
PROGRAMS.freeze
$stdout.sync = true

def matrix
  rows = []
  [256, 1024, 4096, 16_384, 65_536].each do |bits|
    %w[add sub mul square xor shl parse format div rem].each do |op|
      rows << [op, bits, %w[div rem].include?(op) ? bits / 2 : bits]
    end
    rows << ["pow5", bits, bits] if bits <= 16_384
  end
  [128, 1216, 1280, 1344, 2048, 8192, 32_768].each do |bits|
    %w[mul square].each { |op| rows << [op, bits, bits] }
  end
  (22..31).each { |limbs| rows << ["mul", limbs * 64, limbs * 64] }
  [1024, 4096, 16_384].each do |bits|
    rows << ["read", bits, bits]
    %w[mul div rem].each { |op| rows << [op, bits, 63] }
    rows << ["mul", bits, bits / 4]
    rows << ["div", bits, bits - 32]
    rows << ["rem", bits, bits - 32]
  end
  rows.map { |op, bits, width| make_case(op, bits, width) }
end

def make_case(op, bits, width, mode = nil, sample: nil)
  rng = Random.new(107 + bits + (sample || 0))
  # Leading bits 11 vs 10 give a positive difference even for equal widths.
  xs = Array.new(4) { (3 << (bits - 2)) | rng.rand(1 << (bits - 2)) }
  ys = Array.new(4) { (2 << (width - 2)) | rng.rand(1 << (width - 2)) | 1 }
  ys.fill(ys.first) unless mode == "cycle"
  expected = xs.zip(ys).map do |a, b|
    case op
    when "read", "parse", "format" then a
    when "add" then a + b
    when "sub" then a - b
    when "mul" then a * b
    when "square" then a * a
    when "div" then a / b
    when "rem" then a % b
    when "xor" then a ^ b
    when "shl" then a << 13
    when "pow5" then a**5
    else raise op
    end
  end
  check = expected.sum { |v| op == "format" ? v.to_s.size + v.to_s.getbyte(0) : v & 0xffffff }
  args = mode ? [0, *xs, *ys] : [ys.first, *xs]
  { label: [op, bits, width, mode, sample].compact.join("-"), op: op, args: args.map(&:to_s),
    expected: expected.map(&:to_s), sum: check, bits: bits }
end

WORK = {
  "lcg" => 30_000_000, "bits" => 25_000_000, "idiv" => 6_000_000,
  "float" => 15_000_000, "float_method" => 15_000_000, "float_fma" => 15_000_000,
  "recursion" => 34, "collatz" => 150_000,
  "sieve" => 4_000_000, "dot" => 5000, "scan" => 1500, "gather" => 15_000_000,
  "update" => 10_000_000, "map" => 2_000_000, "bytes" => 5000, "buffer" => 5000, "render" => 800_000,
  "append" => 2_000_000, "fib" => 100_000, "factorial" => 9000, "increment" => 500_000
}.freeze

def workloads
  text = "Tungsten-Blood. " * 512
  WORK.map do |op, n|
    answer = case op
             when "fib", "recursion"
               a, b = 0, 1
               n.times { a, b = b, a + b }
               a
             when "factorial" then (1..n).reduce(:*)
             when "increment" then (1 << 4096) + n
             when "append" then n * 10
             when "bytes", "buffer" then n * text.bytes.sum
             when "sieve" then 283_146
             end
    { op: op.delete_suffix("_fma"), label: op, n: n, args: ["131", %w[bytes buffer].include?(op) ? text : "a"],
      answer: answer }
  end
end

def measure(row, program, n)
  program = "b_fma" if row[:label] == "float_fma" && program == "b"
  exe = if program == "old" || program == "old_llvm"
          File.join(BASE, DIVISORS ? "divisors" : "", program == "old" ? "w" : "llvm")
        else
          File.join(DIR, program)
        end
  out, status = Open3.capture2(exe, row[:op], n.to_s, *row[:args])
  context = "#{program} #{row[:label]} n=#{n}"
  raise "#{context} #{status}" unless status.success?
  lines = out.lines(chomp: true)
  ns, answer, allocs = lines.pop.split.map { |v| Integer(v) }
  if row[:expected]
    if n == 4 && lines != row[:expected]
      index = (0...4).find { |i| lines[i] != row[:expected][i] }
      raise "#{context} wrong result #{index}: #{lines[index]&.slice(0, 60)} vs #{row[:expected][index][0, 60]}"
    end
    expected = row[:sum] * (n / 4)
    raise "#{context} checksum #{answer} vs #{expected}" unless answer == expected
  else
    raise "#{context} wrong answer #{answer.to_s[0, 50]} vs #{row[:answer].to_s[0, 50]}" if row[:answer] && answer != row[:answer]
    row[:answer] = answer
  end
  [ns, answer, allocs]
end

def calibrate(row)
  if row[:n]
    PROGRAMS.each { |p| measure(row, p, row[:n]) }
    return row[:n]
  end
  PROGRAMS.each { |p| measure(row, p, 4) }
  # Bound work in the slower implementation and temporary memory per process.
  cap = [8_000_000, 1_500_000_000 / row[:bits]].min
  n = [16, 131_072 / row[:bits] / 4 * 4].max
  loop do
    times = PROGRAMS.map { |p| measure(row, p, n).first }
    next_n = [n * TARGET / [1, times.min].max, n * TARGET * 6 / [1, times.max].max, cap].min
    next_n = [next_n.to_i / 4 * 4, 8].max
    return next_n if times.min >= TARGET / 10 || next_n <= n * 2
    n = [n * 64, next_n].min
  end
end

rows = if DIVISORS && ENV["WORD"] == "1"
         sizes = [512, 1024, 4096, 16_384]
         %w[div rem].product(sizes, [49, 63, 64], %w[fixed cycle]).map do |op, bits, width, mode|
           make_case(op, bits, width, mode)
         end
       elsif DIVISORS
         %w[div rem].product([1024, 4096, 16_384, 65_536], %w[fixed cycle]).map do |op, bits, mode|
           make_case(op, bits, bits / 2, mode)
         end
       elsif ENV["WIDE_WIDTHS"] == "1"
         # Check both sides of the vector, parallel product and
         # decimal split thresholds. Remainder widths count divisor words.
         widths = { "xor" => [15, 16, 17], "rem" => [511, 512, 513, 640, 767, 768],
                    "format" => [1023, 1024, 1025, 2047, 2048, 2049, 4095, 4096] }
         widths.flat_map do |op, words|
           words.map { |n| make_case(op, (op == "rem" ? 128 : 64) * n, 64 * n) }
         end
       elsif ENV["FIXED_WIDTHS"] == "1"
         # Exercise each fixed carry chain and adjacent generic widths.
         %w[add sub].product([2, 3, 4, 5, 8, 16, 17, 24, 25]).map do |op, words|
           make_case(op, words * 64, words * 64)
         end
       elsif ENV["SHIFT_PARSE_WIDTHS"] == "1"
         # For << 13, the full-width input grows a limb and the input
         # 13 bits short keeps the same number of limbs. Include
         # the decimal seed boundary, each short vector length and
         # both sides of the 16-limb boundary.
         widths = [4, 5, 6, 7, 8, 9, 15, 16, 17, 32].flat_map { |n| [64 * n - 13, 64 * n] }
         %w[parse shl].product(widths).map { |op, bits| make_case(op, bits, bits) }
       elsif ENV["BALANCED"] == "1" || ENV["REMAINDERS"] == "1" || ENV["EQUAL"] == "1"
         sizes = [128, 192, 256, 384, 512, 768, 1024, 1280, 1536, 2048, 3072, 4096, 8192, 16_384]
         ops = ENV["REMAINDERS"] == "1" ? %w[rem] : %w[div rem]
         # Optional additional operand sets separate correction patterns
         # from process-to-process variation on the original four inputs.
         samples = ENV["EXTRA_SEEDS"] ? (0..Integer(ENV.fetch("EXTRA_SEEDS"))).to_a : [nil]
         ops.product(sizes, samples).map do |op, bits, sample|
           make_case(op, bits, ENV["EQUAL"] == "1" ? bits : bits - 32, sample: sample)
         end
       else
         matrix + workloads
       end
rows.select! { |row| Regexp.new(ENV.fetch("FILTER", "")).match?(row[:label]) }
abort "no matching cases" if rows.empty?
rows.each do |row|
  row[:n] = calibrate(row)
  warn "checked #{row[:label]} n=#{row[:n]}"
end
if DIVISORS
  rows.group_by { |r| r[:label].delete_suffix("-fixed").delete_suffix("-cycle") }.each_value do |pair|
    common = pair.map { |r| r[:n] }.min
    pair.each { |r| r[:n] = common }
  end
end
header = %w[case round order iterations w_ns llvm_ns b_ns checksum b_heap_allocs]
header << "old_ns" if BASE
header << "old_llvm_ns" if BASELINE_LLVM
puts header.join(",")
# Each program occupies every position once per block. Change the
# cycle between blocks to vary immediate predecessors.
orders = if BASE
           third = BASELINE_LLVM ? %w[b w old old_llvm llvm] : %w[b w old llvm]
           [PROGRAMS, PROGRAMS.reverse, third].flat_map { |a| a.size.times.map { |j| a.rotate(j) } }
         else
           PROGRAMS.permutation.to_a
         end
rng = Random.new(20261224)
RUNS.times do |i|
  rows.shuffle(random: rng).each do |row|
    n = row[:n]
    order = orders[i % orders.size]
    pair = order.to_h { |p| [p, measure(row, p, n)] }
    w, llvm, b = pair.values_at(*PROGRAMS)
    # Do not discard or round up sub-tick samples from a folded loop.
    folded = %w[lcg idiv bytes buffer].include?(row[:label])
    raise row[:label] unless pair.values.all? { |v| (v[0].positive? || (folded && v[0].zero?)) && v[1] == b[1] }
    fields = [row[:label], i + 1, order.join("/"), n, w[0], llvm[0], b[0], w[1] % 1_000_000_007, b[2]]
    fields << pair.fetch("old")[0] if BASE
    fields << pair.fetch("old_llvm")[0] if BASELINE_LLVM
    puts fields.join(",")
  end
  warn "round #{i + 1}/#{RUNS}"
end
