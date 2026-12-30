# frozen_string_literal: true

# Verify the linked loops before timing. The run.rb programs contain
# four untimed calls to print complete results before the timed loop.
require "open3"

def inspect_loops(exe)
  tool = ENV.fetch("LLVM_OBJDUMP", "llvm-objdump")
  out, status = Open3.capture2(tool, "--disassemble-symbols=_w:big_ops", exe)
  raise exe unless status.success?

  code = out.scan(/^([0-9a-f]+): [0-9a-f]{8}\s+(.+)$/).map { |addr, op| [addr.hex, op.split(";").first.strip] }
  { "mul" => "times", "xor" => "xor", "square" => "times" }.to_h do |key, op|
    calls = code.each_index.select { |i| code[i].last.include?("<___w_bigint_#{op}_src>") }
    # Both product loops call times. Each has four untimed calls.
    marker = calls.fetch(key == "square" ? 9 : 4)
    # Square also branches backwards into the conversion block. Find
    # the outer backedge by selecting the lowest branch target.
    cast = (marker...code.size).find { |i| code[i].last.include?("<_w_cast_i64>") }
    raise "missing conversion in #{exe}" unless cast

    edge = (marker...cast).select do |i|
      instr = code[i].last
      instr.start_with?("b.ne\t") && code[i - 1].last.start_with?("cmp\t") &&
        instr.split[1].hex < code[marker].first
    end.min_by { |i| code[i].last.split[1].hex }
    raise "missing loop in #{exe}" unless edge && cast - edge < 32

    start = code.fetch(edge).last.split[1].hex
    first = code.index { |a, _| a == start }
    raise "incomplete loop in #{exe}" unless code[first...cast].any? { |_, ins| ins.include?("<_w_array_get_i64>") }

    # XOR has a second copy of the checksum and backedge after the cast.
    last = (cast..(cast + 10)).find { |i| code[i].last == code[edge].last } || cast
    rows = code[first..last]
    ops = rows.map do |addr, ins|
      if ins.start_with?("bl\t")
        ins[/<([^>]+)>/, 1] || raise("unresolved call")
      elsif ins.match?(/\A(b\.|b\s|tb|cb)/)
        ins.split(" <").first.gsub(/0x1[0-9a-f]{8}/) { |a| (a.hex - addr).to_s }
      else
        ins
      end
    end
    targets = rows.filter_map { |_, ins| ins.split[1].hex if ins.start_with?("bl\t") }
    # Count through the conversion call in the CSV. Check the suffix too.
    [key, { start: start, call: code[marker].first, ops: ops, count: cast - first + 1, targets: targets }]
  end
end

def inputs(op, bits)
  rng = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | rng.rand(1 << (bits - 2)) }
  b = (2 << (bits - 2)) | rng.rand(1 << (bits - 2)) | 1
  results = xs.map do |x|
    case op
    when "xor" then x ^ b
    when "mul" then x * b
    when "square" then x * x
    end
  end
  [[b, *xs].map(&:to_s), results]
end

def measure(path, op, n, args, results)
  out, status = Open3.capture2(path, op, n.to_s, *args)
  lines = out.lines
  raise path unless status.success?
  raise "wrong full result" if n == 4 && lines.first(4).map(&:to_i) != results

  elapsed, actual = lines.last.split.map(&:to_i)
  expected = results.sum { |r| r & 0xffffff } * (n / 4)
  raise "#{path} #{op}" unless actual == expected && elapsed.positive?

  [elapsed, actual]
end

controls = ARGV.delete("--controls")
dir = ARGV.fetch(0)
paths = 16.times.map { |i| File.join(dir, "program-#{i}") }
layouts = paths.map { |path| inspect_loops(path) }
layouts.first.each_key do |op|
  loops = layouts.map { |row| row.fetch(op) }
  raise "not all offsets" unless loops.map { |r| r[:start] % 64 }.uniq.size == 16
  raise "instructions changed" unless loops.map { |r| r[:ops] }.uniq.one?
  raise "callees moved" unless loops.map { |r| r[:targets] }.uniq.one?
  ARGV.drop(1).each do |path|
    old = inspect_loops(path).fetch(op)
    raise "different caller in #{path}" unless old[:ops] == loops.first[:ops]

    warn "#{path} #{op} start=0x#{old[:start].to_s(16)} call=0x#{old[:call].to_s(16)} length=#{old[:count]}"
  end
end
rng = Random.new(1703)
cases = if controls
          [["square", 128], ["square", 256], ["xor", 1024], ["xor", 4096]]
        else
          [["mul", 128], ["mul", 256], ["xor", 256]]
        end
puts "case,round,prefix,address,call,offset,instructions,iterations,elapsed_ns,checksum"
(0..Integer(ENV.fetch("SAMPLES", 16))).each do |round|
  cases.shuffle(random: rng).each do |op, bits|
    args, results = inputs(op, bits)
    paths.each_index.to_a.shuffle(random: rng).each do |i|
      path = paths[i]
      measure(path, op, 4, args, results) if round.zero?
      n = 1_200_000
      elapsed, actual = measure(path, op, n, args, results)
      next if round.zero?

      loop = layouts[i][op]
      puts ["#{op}-#{bits}", round, i, "0x#{loop[:start].to_s(16)}", "0x#{loop[:call].to_s(16)}",
            loop[:start] % 64, loop[:count], n, elapsed, actual].join(",")
    end
  end
  warn "round #{round}"
end
