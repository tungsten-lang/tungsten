# frozen_string_literal: true

# The timed loop checks the low 24 bits. Check all result words, including
# the 2n - 1 vs 2n publication boundary, on the very same release binaries.
require "open3"

dir = ARGV.fetch(0) { File.expand_path("../../../build/blood", __dir__) }
%w[w llvm].each do |backend|
  rng = Random.new(26_122_026)
  count = 0
  [128, 256].each do |width|
    high = (1 << width) - 1
    low = 1 << (width - 64)
    factors = [low, low + 1, high - 2, high] + Array.new(12) { rng.rand(low..high) }
    factors.each do |factor|
      [factor, -factor].each do |rhs|
        a = rng.rand(low..high)
        [[low, high, -high, -low], [rhs, -rhs, a, -a], [low - 1, high + 1, 1 - low, -high - 1]].each do |lhs|
          expected = lhs.map { |v| v * rhs }
          out, err, status = Open3.capture3(File.join(dir, backend), "mul", "4", rhs.to_s, *lhs.map(&:to_s))
          raise "#{backend} failed #{err}" unless status.success?

          lines = out.lines(chomp: true)
          raise "#{backend} product mismatch for #{lhs} by #{rhs}" unless lines.first(4) == expected.map(&:to_s)

          checksum = Integer(lines.fetch(4).split.fetch(1))
          raise "#{backend} checksum mismatch" unless checksum == expected.sum { |v| v & 0xffffff }

          count += lhs.size
        end
      end
    end
  end
  puts "#{backend} passed #{count} full-product checks"
end

# Check the profile-specific route as well as the arithmetic. The callable
# aliases are stable across content-hashed symbol renaming.
if (input = ENV["M3_MAX_IR"])
  ir = File.read(input)
  aliases = ir.scan(/^@"w:([^"]+)" = hidden alias i8, ptr @(\w+)/).to_h
  operator = aliases.fetch("BigInt#*__ovl_BigInt")
  body = ir[/^define [^\n]*?@#{operator}\(.*?^}/m] or raise "Missing BigInt multiplication"
  %w[__bigint_mul2_raw __bigint_mul4_raw __bigint_times_general_raw].each do |callee|
    raise "Missing #{callee} route" unless body.include?("call i64 @#{aliases.fetch(callee)}(")
  end
  puts "M3 Max direct and general products present"
end
