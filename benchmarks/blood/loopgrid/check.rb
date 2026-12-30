# frozen_string_literal: true

# Exercise the measured programs, including high-word cancellation and
# carries that the timed loop's low 24 checksum bits cannot detect.
require "open3"

def verify(exe, op, rhs, inputs)
  expected = inputs.map do |lhs|
    case op
    when "square" then lhs * lhs
    when "add" then lhs + rhs
    when "xor" then lhs ^ rhs
    end
  end
  out, status = Open3.capture2(exe, op, "4", rhs.to_s, *inputs.map(&:to_s))
  lines = out.lines(chomp: true)
  raise "#{exe} #{op} failed for #{rhs}, #{inputs}" unless status.success? && lines.first(4) == expected.map(&:to_s)
  raise "checksum" unless Integer(lines.fetch(4).split.fetch(1)) == expected.sum { |v| v & 0xffffff }

  inputs.size
end

dir = ARGV.fetch(0) { File.expand_path("../../../build/blood", __dir__) }
%w[w llvm].each do |backend|
  exe = File.join(dir, backend)
  rng = Random.new(8164)
  count = Hash.new(0)
  [128, 256].each do |bits|
    limit = 1 << bits
    min = limit >> 64
    16.times do
      x, y, z = Array.new(3) { rng.rand(min...limit) }
      count["square"] += verify(exe, "square", x, [x, -y, min, limit - 1])
      next unless bits == 256

      count["add"] += verify(exe, "add", z, [limit - 1, min, x, -y])
      count["add"] += verify(exe, "add", -z, [1 - limit, -min, -x, y])
    end
  end
  [8, *(9..17), 31, 32, 33, 48, 64, 255, 256, 1024].each do |words|
    top = 1 << (64 * words - 1)
    rhs, lhs = Array.new(2) { top | rng.rand(top) }
    count["xor"] += verify(exe, "xor", rhs, [rhs, rhs ^ 7, rhs ^ ((1 << 47) - 1), rhs ^ (1 << 47)])
    count["xor"] += verify(exe, "xor", rhs, [lhs, rhs ^ (top >> 64), rhs ^ (top >> 1), top * 2 - 1])
    count["xor"] += verify(exe, "xor", rhs, [rhs << 64, rhs >> 64, -lhs, -rhs])
    count["xor"] += verify(exe, "xor", -rhs, [-lhs, -rhs, lhs, rhs])
  end
  puts "#{backend} passed #{count} full results"
end

if (file = ENV["M3_MAX_IR"])
  ir = File.read(file)
  aliases = ir.scan(/^@"w:([^"]+)" = hidden alias i8, ptr @(\w+)/).to_h
  body = lambda do |name|
    ir[/^define [^\n]*?@#{aliases.fetch(name)}\(.*?^}/m] or raise "missing #{name}"
  end
  %w[BigInt#^__ovl_BigInt __bigint_xor_raw].each do |name|
    raise "missing wide XOR in #{name}" unless body.call(name).include?("@w_bigint_xor_wide_raw(")
  end
  raw = body.call("__bigint_sqr4_raw")
  raise "wrong pool class" unless raw.include?("@w_bigint_alloc_hot8_raw(")
  raise "separate finish" if raw.include?("@w_bigint_sqr4_finish_raw(")

  label = raw[/call i64 @(\w+)\(i64 %\w+, i64 %\.a\)/, 1] or raise "missing square kernel"
  asm = ir[/^module asm "_#{label}:".*?^module asm "ret"/m] or raise "missing assembly"
  { "mul" => 10, "umulh" => 10, "ldp" => 2, "stp" => 4, "ldr" => 0 }.each do |op, n|
    raise "wrong #{op} count" unless asm.scan(/^module asm "#{op} /).size == n
  end
  puts "Verified ARM64 four-word square and wide XOR paths"
end
