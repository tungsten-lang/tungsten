# frozen_string_literal: true

# Run match.w's four-result mode. Compare every digit of the result
# and the checksum that the timed loop actually uses.
require "open3"

dir = ARGV.fetch(0)

def method_ir(ir, name)
  target = ir[/^@"w:#{name}" = .*ptr @(\w+)$/, 1] or raise "missing #{name}"
  ir[/^define [^\n]*@#{target}\(.*?^}/m] or raise "missing body of #{name}"
end

if (specs = ARGV[1])
  recurrence = File.read(File.join(specs, "cinder", "masked_recurrences_spec.ll"))
  exit_mask = /select i1 %\w+, i64 255, i64 -1/
  raise "missing guarded exit mask" unless method_ir(recurrence, "sparse_state").match?(exit_mask)
  raise "lost bit 8" if method_ir(recurrence, "wide_key").match?(exit_mask)
  %w[cinder clang].each do |backend|
    ir = File.read(File.join(specs, backend, "int_temp_release_spec.ll"))
    body = method_ir(ir, "shifted_words")
    shift = body.match(/(%\w+) = call i64 @w_bigint_shl(?:_limb)?\(i64 (%\w+),/)
    raise "#{backend} test did not exercise a BigInt shift" unless shift

    result, input = shift.captures
    read = body.index("@__w_cast_i64_fast(i64 #{result})")
    release = body.index("@__w_int_temp_release(i64 1, i64 #{result}, i64 #{input},")
    raise "shift release must follow the read and guard its input" unless read && release && read < release
    raise "missing shared helper" unless ir.include?("call void @__w_int_temp_release_one(")
  end
  puts "Checked guarded switch masks and single-witness shift releases"
end

rng = Random.new(47_517)
cases = []
word = (1 << 63) - 25
[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 15, 16, 17, 23, 24, 25, 31, 32, 33, 48, 56, 63, 64, 65].each do |n|
  high = 1 << (64 * n)
  low = n == 1 ? (1 << 48) : high >> 64
  xs = [high - 1, -rng.rand(low...high), low + 1, 3 - high]
  [word, -word].each do |b|
    cases << ["mul", b, xs, xs.map { |x| x * b }]
  end
  narrow = [word, -word, word - 1, 1 << 48]
  rhs = rng.rand(low...high)
  cases << ["mul", rhs, narrow, narrow.map { |x| x * rhs }]
  # Low leading words force the fallback. Include a one-limb quotient
  # that no longer fits a tagged integer and both signs of the divisor.
  [low + 1, rhs, -rhs, 1 - high].each do |b|
    values = [high - 1, -b, b.abs - 1, 1 - high]
    expected = values.map { |v| (v.abs / b.abs) * ((v.negative? == b.negative?) ? 1 : -1) }
    cases << ["div", b, values, expected]
  end
  cases << ["pow5", rhs, xs, xs.map { |x| x**5 }] if n <= 8
end

%w[w llvm].each do |name|
  cases.each do |op, rhs, input, expected|
    text, status = Open3.capture2(File.join(dir, name), op, "4", rhs.to_s, *input.map(&:to_s))
    lines = text.lines.map(&:chomp)
    raise "#{name} #{op} divisor or multiplier #{rhs}" unless status.success? && lines.take(4) == expected.map(&:to_s)
    checksum = expected.sum { |x| x & 0xff_ffff }
    raise "#{name} #{op} timed result" unless lines.fetch(4).split.last.to_i == checksum
  end
  puts "#{name} matched Ruby on #{cases.size * 4} complete products, quotients and powers"
end
