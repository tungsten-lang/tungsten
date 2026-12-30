# frozen_string_literal: true

# Exercise the linked benchmark programs with lengths the timing harness
# does not cover. All timed reads normally use whole cycles and both
# alternating loops and adjacent writes normally end on a pair boundary.
require "open3"

def checksum(program, *args)
  out, err, status = Open3.capture3(program, *args.map(&:to_s))
  raise "#{program} failed #{err}" unless status.success?

  Integer(out.lines.last.split.fetch(1))
end

dir = ARGV.fetch(0) { File.expand_path("../../../build/blood", __dir__) }
{ "w" => "cinder", "llvm" => "clang" }.each do |name, backend|
  totals = [0, 1, 2, 3, 4, 5, 7, 8, 9, 33, 1027]
  [64, 256, 576, 1024, 4096, 16_384].each do |bits|
    words = [(1 << bits) - 3, -((1 << bits) + 7), -19, 40]
    totals.each do |n|
      expected = n.times.sum { |i| words[i % 4] & 0xffffff }
      actual = checksum(File.join(dir, name), "read", n, 1, *words)
      raise "#{name} read #{bits} #{n}" unless actual == expected
    end
  end

  wide = ("abcdefghijklmnopqrstuvwxyz" * 2)[0, 40]
  [3, 4, 5, 11, 128, 10_001].each do |n|
    [["append", 1, "a" * n], ["pairs", 1, "aa" * n],
     ["alternating", 1, ("ab" * n)[0, n]], ["pairs", 40, wide * (2 * n)]].each do |group, width, text|
      expected = text.bytesize + text.getbyte(0) + text.getbyte(-1) + text.getbyte(width + 1)
      actual = checksum(File.join(dir, group, backend), width, n)
      raise "#{backend} #{group} width #{width} n #{n}" unless actual == expected
    end
  end
  puts "#{backend} passed 66 cyclic read and 24 append checks"
end

# Optional Apple ARM64 check. Exercise the same instruction words that
# were linked by each backend, with inaccessible pages next to the data.
if ENV["LLVM_OBJDUMP"] && RUBY_PLATFORM.include?("arm64-darwin")
  require "tmpdir"
  root = File.expand_path("../../..", __dir__)
  source = File.read("#{root}/core/runtime/bigint_rt.w")
  asm = source[/^  fn __asm_bn_funnel\([^\n]*\n    asm <<~ASM\n(.*?)^    ASM$/m, 1]
  raise "Missing ARM64 funnel" unless asm

  objdump = ENV.fetch("LLVM_OBJDUMP")
  Dir.mktmpdir("tungsten-funnel") do |tmp|
    File.write("#{tmp}/leaf.s", ".text\n.globl _shift_words\n.p2align 2\n_shift_words:\n#{asm}")
    exe = "#{tmp}/funnel"
    system(File.join(File.dirname(objdump), "clang"), "-O2", "-UNDEBUG", "-Wall", "-Werror",
           "#{__dir__}/funnel.c", "#{tmp}/leaf.s", "-o", exe, exception: true)
    dump, err, status = Open3.capture3(objdump, "--disassemble-symbols=_shift_words", exe)
    raise err unless status.success?

    words = dump.scan(/^\h+:\s+(\h{8})\s+/).flatten.map(&:hex)
    raise "Missing instructions" if words.empty?

    bytes = words.pack("V*")
    %w[w llvm].each do |name|
      raise "#{name} differs from the assembled shift leaf" unless File.binread(File.join(dir, name)).include?(bytes)
    end
    system(exe, exception: true)
  end
end
