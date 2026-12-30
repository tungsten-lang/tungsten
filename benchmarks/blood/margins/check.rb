# frozen_string_literal: true

# Use the release programs and the same operation names as the timing
# harness. Check small, non-power-of-two and out-of-domain inputs too.
require "open3"

def answer(path, *args)
  stdout, stderr, status = Open3.capture3(path, *args.map(&:to_s))
  raise "#{path} #{args.inspect} #{stderr}" unless status.success?

  Integer(stdout.lines.last.split.fetch(1))
end

def signed(x)
  ((x + (1 << 63)) & ((1 << 64) - 1)) - (1 << 63)
end

dir = ARGV.fetch(0) { File.expand_path("../../../build/blood", __dir__) }
old = ENV["BASELINE"]
mask = (1 << 31) - 1
%w[w llvm].each do |name|
  exe = File.join(dir, name)
  count = 0
  check = lambda do |expected, *args|
    value = answer(exe, *args)
    raise "#{name} #{args.inspect} expected #{expected}, got #{value}" unless value == expected

    count += 1
  end
  [-91, 0, 1, 131, mask, mask + 99, 1 << 48].each do |seed|
    [0, 1, 2, 7, 31, 64, 255, 1025].each do |n|
      x = y = z = seed
      n.times do |i|
        x = (x * 1_664_525 + 1_013_904_223) & mask
        y = signed(y * 131_071 + i).remainder(1_000_000_007)
        z = ((z << 13) ^ (z >> 7) ^ i) & mask
      end
      check.call(x, "lcg", n, seed, "a")
      check.call(y, "idiv", n, seed, "a")
      check.call(z, "bits", n, seed, "a")
    end
  end
  [0, 1, 2, 7, 11, 128].each do |n|
    ["", "a", "12345678", "abcdefg" * 31].each do |text|
      %w[buffer bytes].each { |op| check.call(text.bytes.sum * n, op, n, 131, text) }
    end
    length = (1..n).sum do |start|
      x = start
      steps = 0
      while x > 1
        x = x.even? ? x / 2 : x * 3 + 1
        steps += 1
      end
      steps
    end
    check.call(length, "collatz", n, 131, "a")
  end
  # Sum across array elements independently of the compiler's grouping
  # of consecutive outer masks. Include a non-permutation and a tail.
  [0, 1, 7, 8, 17, 73].each do |n|
    seed = n.even? ? 42 : 131
    total = (0...65_536).sum do |j|
      word = (j * seed) & 65_535
      n.times.sum { |i| word ^ i }
    end
    check.call(total, "scan", n, seed, "a")
  end
  if old
    %w[float float_method].product([0, 1, 1023, 1024, 1025, 250_019, 1_000_123], [-91, 131]).each do |op, n, seed|
      args = [op, n, seed, "a"]
      check.call(answer(File.join(old, name), *args), *args)
    end
  end
  puts "#{name} passed #{count} release checks"
end

if (file = ENV["M3_MAX_IR"])
  ir = File.read(file)
  %w[w_try_iterate_indexed_mod w_iterate_affine_i64 w_array_try_exact_dot w_array_byte_sum
     w_array_range_bit_sum w_string_byte_sum].each do |op|
    raise "missing #{op}" unless ir.include?("call i64 @#{op}(")
  end
  raise "missing exact period checks" unless ir.scan(/^period\.check\.\d+:/).size >= 2
  raise "missing parallel shifts" unless ir.include?('call i64 asm "eor ')
  puts "M3 Max LLVM fast paths present"
end
