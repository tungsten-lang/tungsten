# frozen_string_literal: true

# Check the actual release drivers. At four iterations they print the full
# results as well as the low-word checksum used during the timed loops.
require "open3"

def check_values(exe, operation, inputs)
  inputs.each_slice(4) do |args|
    out, err, status = Open3.capture3(exe, operation, "4", "1", *args)
    raise "#{exe} #{operation} failed #{err}" unless status.success?

    expected = args.map { |s| yield Integer(s, 10) }
    lines = out.lines(chomp: true)
    raise "#{operation} mismatch for #{args}" unless lines.take(4) == expected.map(&:to_s)
    checksum = expected.sum { |v| v & 0xffffff }
    raise "#{operation} checksum for #{args}" unless Integer(lines.fetch(4).split.fetch(1)) == checksum
  end
  puts "#{File.basename(exe)} #{operation} passed #{inputs.length} full-value checks"
end

# A five-digit head followed by sixteen complete groups. Exercise all
# three-digit prefixes in both the register seed and the multiply loop.
nines = "9" * (14 * 19)
decimals = 1000.times.map do |i|
  group = format("%03d1234567898765432", i)
  sign = i.odd? ? "-" : ""
  "#{sign}12345#{group}#{nines}#{group}"
end

# A shift by 13 first gains a word at bit 64*n - 13 (zero based).
shifts = [4, 5, 6, 7, 8, 9, 15, 16, 17, 32, 64].flat_map do |words|
  threshold = 1 << (64 * words - 13)
  [threshold - 1, threshold, threshold + 1, (threshold << 13) - 1].flat_map { |n| [n.to_s, (-n).to_s] }
end

dir = ARGV.fetch(0) { File.expand_path("../../../build/blood", __dir__) }
%w[w llvm].each do |name|
  exe = File.join(dir, name)
  check_values(exe, "parse", decimals) { |n| n }
  check_values(exe, "shl", shifts) { |n| n << 13 }
end

# Optional linked-code regression check for the Apple ARM64 comparison.
if ENV["LLVM_OBJDUMP"]
  asm, err, status = Open3.capture3(ENV.fetch("LLVM_OBJDUMP"), "--disassemble-symbols=_w_bigint_shl",
                                   File.join(dir, "llvm"))
  raise err unless status.success?

  entry = asm[/<_w_bigint_shl>:\s*\h+:\s+\h+\s+(\S+)/, 1]
  raise "Missing ARM64 shift entry" unless entry
  raise "Shift still jumps to a private implementation" if entry == "b"
  puts "Clang shift entry contains the implementation"
end
