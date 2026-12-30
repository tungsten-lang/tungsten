# frozen_string_literal: true

# Compare scratch reserved in IR and total linked frame size on Darwin ARM64.
require "fileutils"
require "open3"

root = File.expand_path("../../..", __dir__)
dir = "#{root}/build/blood/frames"
FileUtils.mkdir_p(dir)
source = "#{dir}/cycles.w"
sizes = [1, 2, 8]
File.open(source, "w") do |out|
  sizes.each do |count|
    out.puts <<~W
      -> cycles_#{count}(limit_#{count}) (i64) i64
        Tungsten.noinline!
        xs = []
        k = 0 ## i64
        while k < 4
          xs.push((1 << 192) + k + 1)
          k += 1
        sum = 0 ## i64
        i = 0 ## i64
    W
    count.times do |idx|
      out.puts "  i = 0" unless idx.zero?
      out.puts "  while i < limit_#{count}", "    v = xs[i & 3] ## big", "    sum += (v ## i64) & 65535", "    i += 1"
    end
    out.puts "  sum", ""
  end
  out.puts "n = argv()[0].to_i()"
  sizes.each { |count| out.puts "<< cycles_#{count}(n)" }
end

def linked_frame(exe, symbol)
  return unless RUBY_PLATFORM.include?("arm64-darwin") && ENV["LLVM_OBJDUMP"]

  asm, status = Open3.capture2(ENV.fetch("LLVM_OBJDUMP"), "--disassemble-symbols=_#{symbol}", exe)
  raise "Missing #{symbol}" unless status.success? && asm.include?("<_#{symbol}>:")

  # The examples use fixed frames. Include prologue pre-index spills.
  frame = 0
  asm.each_line do |line|
    break if line.match?(/\s(?:bl|blr|b\.|cbz|cbnz|ret)\s/)

    frame += Integer(Regexp.last_match(1)) if line =~ /\[sp, #-(\w+)\]!/
    frame += Integer(Regexp.last_match(1)) if line =~ /sub\s+sp, sp, #(\w+)/
  end
  raise "Unrecognized prologue in #{symbol}" unless frame.positive?

  frame
end

puts "compiler,loops,scratch_bytes,frame_bytes"
{ "old" => ENV["OLD_COMPILER"], "new" => "#{root}/bin/tungsten-compiler" }.each do |label, compiler|
  next unless compiler

  exe = "#{dir}/#{label}"
  env = { "TUNGSTEN_BACKEND" => "clang", "TUNGSTEN_ROOT" => root, "TUNGSTEN_INCREMENTAL" => "0",
          "TUNGSTEN_LL_PATH" => "#{exe}.ll" }
  system(env, compiler, "compile", "--release", "--out", exe, source, out: $stderr, exception: true)
  ir = File.read("#{exe}.ll")
  ["0", "3", "64"].each do |n|
    out, status = Open3.capture2(exe, n)
    reference = n.to_i.times.sum { |i| (i & 3) + 1 }
    raise "Wrong sums for #{n}" unless status.success? && out.lines.map(&:to_i) == sizes.map { |count| reference * count }
  end
  sizes.each do |count|
    match = ir.match(/^define [^\n]*?@(\w+)\(i64 %\.limit_#{count}\)[^\n]*\n(.*?)^}/m)
    raise "Missing #{count} loop function" unless match

    symbol, body = match.captures
    scratch = body.scan(/alloca \[(\d+) x i64\]/).flatten.sum { |words| words.to_i * 8 }
    raise "Missing cycle guards" unless body.scan("call i64 @w_array_try_decode_period").size == count
    raise "Expected shared storage" if label == "new" && scratch != 32

    puts [label, count, scratch, linked_frame(exe, symbol)].join(",")
  end
end
