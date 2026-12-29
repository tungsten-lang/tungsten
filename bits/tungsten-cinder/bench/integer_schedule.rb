# frozen_string_literal: true

# Offline AArch64 alternatives. The C driver checks every result against
# an independent scalar reference and rotates the order each round.
require "tmpdir"
require "rbconfig"

abort "run natively on AArch64" unless %w[arm64 aarch64].include?(RbConfig::CONFIG["host_cpu"])
darwin = RUBY_PLATFORM.include?("darwin")
kernels = {}
[1, 4].each do |lanes|
  %w[madd split].each do |kind|
    ops = 8.times.flat_map do |i|
      x = "x#{4 + i % lanes}"
      kind == "madd" ? ["madd #{x}, #{x}, x2, x3"] : ["mul #{x}, #{x}, x2", "add #{x}, #{x}, x3"]
    end
    kernels["mul#{lanes}_#{kind}"] = ops
  end
end
%w[index pair].each do |kind|
  kernels["address_#{kind}"] = 8.times.flat_map do
    load = kind == "index" ? ["ldr x4, [x0, x4, lsl #3]"] : ["add x8, x0, x4, lsl #3", "ldr x4, [x8]"]
    load + ["and x4, x4, #4095"]
  end
end
%w[ahead interleave].each do |kind|
  ops = ["adds xzr, xzr, xzr"]
  2.times do |i|
    off = i * 64
    first = ["ldp x8, x9, [x0, ##{off}]", "ldp x10, x11, [x0, ##{off + 32}]"]
    second = ["ldp x12, x13, [x0, ##{off + 16}]", "ldp x14, x15, [x0, ##{off + 48}]"]
    adds = ["adcs x8, x8, x10", "adcs x9, x9, x11"]
    ops.concat(first + (kind == "ahead" ? second + adds : adds + second))
    ops.concat(["adcs x12, x12, x14", "adcs x13, x13, x15",
                "stp x8, x9, [x0, ##{off}]", "stp x12, x13, [x0, ##{off + 16}]"])
  end
  kernels["carry_#{kind}"] = ops
end

Dir.mktmpdir("cinder-integer") do |dir|
  File.open("#{dir}/probe.s", "w") do |f|
    f.puts ".text"
    kernels.each do |name, ops|
      sym = darwin ? "_#{name}" : name
      f.puts ".p2align 6", ".globl #{sym}", "#{sym}:", "mov x4, #0", "mov x5, #1", "mov x6, #2", "mov x7, #3",
             ".p2align 6", "1:", ops, "subs x1, x1, #1", "b.ne 1b", "add x4, x4, x5", "add x6, x6, x7",
             "add x0, x4, x6", "ret"
    end
    f.puts '.section .note.GNU-stack,"",%progbits' unless darwin
  end
  File.open("#{dir}/table.h", "w") do |f|
    kernels.each_key { |name| f.puts "extern kernel #{name};" }
    f.puts "static struct variant cases[] = {"
    kernels.each_key { |name| f.puts %({ "#{name}", #{name} },) }
    f.puts "};"
  end
  source = File.join(__dir__, "integer_schedule.c")
  system(ENV.fetch("CC", "clang"), "-O3", "-I", dir, source, "#{dir}/probe.s", "-o", "#{dir}/probe", exception: true)
  system("#{dir}/probe", exception: true)
end
