# frozen_string_literal: true

# Exercise the four-limb vector path, the trim/demotion path and both
# operand orders of the general loop in the measured executables.
require "open3"

dir = ARGV.fetch(0) { File.expand_path("../../../build/blood", __dir__) }
%w[w llvm].each do |backend|
  rng = Random.new(4009)
  count = 0
  12.times do
    b = rng.rand((1 << 192)...(1 << 256))
    [b, -b].each do |rhs|
      operands = [rhs, rhs ^ 7, rhs ^ ((1 << 47) - 1), rhs ^ (1 << 47)]
      operands.concat([63, 64, 127, 128, 191, 192, 255, 256].map { |k| rhs ^ (1 << k) })
      operands.concat([b >> 64, b << 64, -b, rng.rand((1 << 192)...(1 << 256))])
      operands.each_slice(4) do |lhs|
        out, status = Open3.capture2(File.join(dir, backend), "xor", "4", rhs.to_s, *lhs.map(&:to_s))
        expected = lhs.map { |v| v ^ rhs }
        lines = out.lines(chomp: true)
        raise "#{backend} XOR failed" unless status.success?
        raise "#{backend} XOR mismatch for #{lhs} and #{rhs}" unless lines.first(4) == expected.map(&:to_s)
        raise "checksum" unless Integer(lines.fetch(4).split.fetch(1)) == expected.sum { |v| v & 0xffffff }

        count += 4
      end
    end
  end
  puts "#{backend} passed #{count} full XOR checks"
end

if (file = ENV["M3_MAX_IR"])
  ir = File.read(file)
  aliases = ir.scan(/^@"w:([^"]+)" = hidden alias i8, ptr @(\w+)/).to_h
  body = lambda do |name|
    ir[/^define [^\n]*?@#{aliases.fetch(name)}\(.*?^}/m] or raise "missing #{name}"
  end
  [2, 4].each do |words|
    raw = body.call("__bigint_mul#{words}_raw")
    raise "wrong pool class" unless raw.include?("@w_bigint_alloc_hot#{words * 2}_raw(")
    # Module assembly has a hashed label instead of a public alias.
    label = raw[/call i64 @(\w+)\(i64 %\w+, i64 %\.a, i64 %\.b\)/, 1] or raise "missing kernel"
    asm = ir[/^module asm "_#{label}:".*?^module asm "ret"/m] or raise "missing assembly"
    raise "reloaded partials" unless asm.scan(/^module asm "ldp /).size == words && !asm.include?('asm "ldr ')
    %w[mul umulh].each do |op|
      raise "product count" unless asm.scan(/^module asm "#{op} /).size == words * words
    end
    raise "separate row or finish" if raw.match?(/@w_bigint_mul\d+_(?:first_row|finish)_raw/)
  end
  target = aliases.fetch("__bigint_bw_xor4_result")
  %w[BigInt#^__ovl_BigInt __bigint_xor_raw].each do |name|
    raise "missing XOR route in #{name}" unless body.call(name).include?("@#{target}(")
  end
  raw_xor = body.call("__bigint_xor_raw")
  other = "__bigint_xor_positive_equal"
  raise "missing general XOR route" unless raw_xor.include?("@#{aliases.fetch(other)}(")
  attributes = body.call(other).lines.first[/#(\d+)/, 1]
  raise "general XOR must stay separate" unless attributes && ir.match?(/^attributes ##{attributes} = .*\bnoinline\b/)

  xor = body.call("__bigint_bw_xor4_result")
  raise "missing four-word allocation" unless xor.include?("@w_bigint_alloc_hot4_raw(")
  raise "missing four-word XOR" unless xor.include?("@#{aliases.fetch('__bigint_bw_xor4')}(")
  raise "missing trim path" unless xor.include?("@w_bigint_seal_raw(")

  puts "Verified M3 Max product and XOR paths"
end
