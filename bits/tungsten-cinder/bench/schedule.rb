# frozen_string_literal: true

# Offline AArch64 schedule exploration. All generated code is from the fixed
# template below. Never execute input programs or run a timer in the compiler.
require "tmpdir"
require "rbconfig"

abort "run natively on AArch64" unless %w[arm64 aarch64].include?(RbConfig::CONFIG["host_cpu"])
DARWIN = RUBY_PLATFORM.include?("darwin")
KERNELS = {}

def kernel(name, width, mapped, instructions)
  # x0 = base, x1 = number of 64/128-byte blocks, x2 = passes, x3 = mask.
  body = ["mov x5, x0", "dup v24.2d, x3"]
  width.times { |i| body << "movi v#{i}.16b, #0" }
  body += ["1:", "mov x0, x5", "mov x4, x1", ".p2align 6", "2:", *instructions,
           "subs x4, x4, #1", "b.ne 2b", "subs x2, x2, #1", "b.ne 1b"]
  (1...width).each { |i| body << "add v0.2d, v0.2d, v#{i}.2d" }
  body += ["addp d0, v0.2d", "fmov x0, d0", "ret"]
  KERNELS[name] = [width, mapped, body]
end

# All 6! permutations of two independent load pairs and four wrapping
# additions. Each consumer must follow its load. Pointer update stays
# outside the search so neither load can see the next iteration's base.
ops = ["ldp q16, q17, [x0]", "ldp q18, q19, [x0, #32]"]
4.times { |i| ops << "add v#{i}.2d, v#{i}.2d, v#{16 + i}.2d" }
(0..5).to_a.permutation do |order|
  next unless (2..5).all? { |i| order.index((i - 2) / 2) < order.index(i) }
  kernel("order_#{order.join}", 4, false, ops.values_at(*order) + ["add x0, x0, #64"])
end
raise "wrong search size" unless KERNELS.size == 80

# Match emit_reduction's four load pairs. Compare identical accumulator
# counts with different distances from each load to its first consumer.
[false, true].each do |mapped|
  [1, 2].each do |lanes|
    [1, 2, 4].each do |ahead|
      loads = []
      compute = []
      4.times do |pair|
        i = pair * 2
        offset = ((pair + 1) % 4) * 32
        loads << if lanes == 2
                   addr = pair == 3 ? "[x0], #128" : "[x0, ##{offset}]"
                   ["ldp q#{16 + i}, q#{17 + i}, #{addr}"]
                 else
                   # Load the second vector before the postincrement.
                   addr = pair == 3 ? "[x0], #128" : "[x0, ##{offset}]"
                   ["ldr q#{17 + i}, [x0, ##{offset + 16}]", "ldr q#{16 + i}, #{addr}"]
                 end
        compute << [i, i + 1].flat_map do |j|
          v = "v#{16 + j}"
          seq = mapped ? ["eor #{v}.16b, #{v}.16b, v24.16b"] : []
          seq << "add v#{j}.2d, v#{j}.2d, #{v}.2d"
        end
      end
      instructions = loads.shift(ahead).flatten
      compute.each do |pair|
        instructions.concat(pair)
        instructions.concat(loads.shift) unless loads.empty?
      end
      kernel("#{mapped ? 'xor' : 'sum'}_#{lanes == 2 ? 'ldp' : 'ldr'}_#{ahead}", 8, mapped, instructions)
    end
  end
end

Dir.mktmpdir("cinder-order") do |dir|
  File.open("#{dir}/probe.s", "w") do |f|
    f.puts ".text"
    KERNELS.each do |name, (_, _, body)|
      sym = DARWIN ? "_#{name}" : name
      f.puts ".p2align 6", ".globl #{sym}", "#{sym}:", body.join("\n")
    end
    f.puts '.section .note.GNU-stack,"",%progbits' unless DARWIN
  end
  File.open("#{dir}/table.h", "w") do |f|
    KERNELS.each_key { |name| f.puts "extern kernel #{name};" }
    f.puts "static struct variant cases[] = {"
    KERNELS.each { |name, (width, mapped, _)| f.puts %({ "#{name}", #{name}, #{width}, #{mapped ? 1 : 0} },) }
    f.puts "};"
  end
  source = File.join(__dir__, "schedule.c")
  system(ENV.fetch("CC", "clang"), "-O3", "-I", dir, source, "#{dir}/probe.s", "-o", "#{dir}/probe", exception: true)
  system("#{dir}/probe", exception: true)
end
