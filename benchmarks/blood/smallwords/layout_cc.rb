#!/usr/bin/env ruby
# frozen_string_literal: true

# Test-only TUNGSTEN_CC wrapper for the sharded arm64 Darwin release link.
# Recompile just the caller's shard. Keep the other object files, link
# order, flags and total padding fixed across all 16 executables.

cc = ENV.fetch("LAYOUT_CLANG")
dir = ENV.fetch("LAYOUT_DIR")
args = ARGV.dup
source = args.find { |arg| arg.match?(%r{/shard\d+\.ll\z}) }
marker = File.join(dir, "caller")
if source && (symbol = File.read(source)[/^@"w:big_ops" = .*ptr @(\w+)/, 1])
  output = args.fetch(args.index("-o") + 1)
  asm = File.join(dir, "caller.s")
  system(cc, *args.take(args.index("-c")), "-S", "-x", "ir", source, "-o", asm, exception: true)
  code = File.binread(asm)
  first = code.index("\n", code.index(/^_#{symbol}:/)) + 1
  last = code.index(/^\s*; -- End function/, first)
  raise "missing end of #{symbol}" unless last

  16.times do |i|
    text = code[0...first] + "\tnop\n" * i + code[first...last] + "\tnop\n" * (16 - i) + code[last..]
    variant = File.join(dir, "caller-#{i}")
    File.binwrite("#{variant}.s", text)
    system(cc, "-c", "#{variant}.s", "-o", "#{variant}.o", exception: true)
  end
  File.write(marker, output)
elsif !args.include?("-c") && File.file?(marker) && (index = args.index(File.read(marker)))
  16.times do |i|
    link = args.dup
    link[index] = File.join(dir, "caller-#{i}.o")
    link[link.index("-o") + 1] = File.join(dir, "program-#{i}")
    system(cc, *link, exception: true)
  end
end
exec(cc, *args)
