# frozen_string_literal: true

require "open3"

# --release output from benchmarks/blood/build.rb and the shifted square spec.
def body(ir, name)
  symbol = ir[/^@"w:#{Regexp.escape(name)}" = .*ptr @(\w+)$/, 1] or raise "missing #{name}"
  ir[/^define [^\n]*@#{symbol}\(.*?^}/m] or raise "missing body of #{name}"
end

def check_ir(ir, name)
  code = body(ir, name)
  guard = /br i1 .*label %sqr_locked\.shape\.\d+, label %sqr_locked\.slow\.\d+/
  raise "missing guarded square in #{name}" unless code.match?(guard)
  raise "immediate fallback lost" unless code.match?(/^sqr_locked\.slow\.\d+:\n  %\w+ = call i64 @w_mul\(/)
  raise "indirect four-limb square" unless code.match?(/^sqr_locked\.four\.\d+:\n  %\w+ = call i64 @__w_bigint_sqr4_src\(/)
  blocks = code.scan(/^sqr_locked\.(?:one|two|three|four|exact)\.\d+:\n(.*?)^  br label %sqr_locked\.done/m).flatten
  raise "no square leaves" if blocks.empty?

  blocks.each do |block|
    result = block[/^  (%\w+) = call i64 @__w_bigint_\w+\(/, 1] or raise "missing worker"
    raise "shared a fresh product" if block.include?("@__w_int_alias_seal(i64 #{result},")
    next unless name == "big_ops" && block.include?("@__w_int_temp_release(")

    slot = block[/store i64 #{result}, ptr (%[\w.]+)/, 1] or raise "missing join store"
    previous = block[/  (%\w+) = load i64, ptr #{Regexp.escape(slot)},/, 1] or raise "lost prior temporary"
    raise "wrong temporary released" unless block.include?("@__w_int_temp_release(i64 0, i64 #{previous},")
  end
  if name == "big_ops"
    raise "unreleased products" unless blocks.any? { |block| block.include?("@__w_int_temp_release(") }
  end
end

drivers, modules, specs = ARGV
if modules
  %w[match.ll clang.ll].each do |file|
    ir = File.read(File.join(modules, file))
    check_ir(ir, "big_ops")
    raw = body(ir, "__bigint_xor_raw")
    attr = raw.lines.first[/#(\d+)/, 1]
    raise "missing inline XOR entry" unless attr && ir.match?(/^attributes ##{attr} = .*\balwaysinline\b/)
    %w[__bigint_bw_xor4_result __bigint_bw_xor16_result].each do |name|
      target = ir[/^@"w:#{name}" = .*ptr @(\w+)$/, 1]
      raise "lost #{name} in #{file}" unless target && raw.include?("@#{target}(")
    end
  end
end
if specs
  %w[cinder clang].each do |backend|
    ir = File.read(File.join(specs, backend, "bigint_shifted_square_spec.ll"))
    # Identical functions can be merged under either spelling.
    check_ir(ir, ir.include?(%q{@"w:inferred_square"}) ? "inferred_square" : "bignum_square")
    raise "specialized distinct operands" if body(ir, "inferred_product").include?("sqr_locked.")
  end
end

# Check every digit in four-result mode. Include sign overlays and top-limb
# cancellation, neighbors of the fixed leaves and carry at the end of a group.
rng = Random.new(81_960)
tests = []
[1, 2, 3, 4, 5, 6, 7, 8, 9, 15, 16, 17, 24, 31, 32, 33, 48, 56, 63, 64, 65, 72, 96, 128].each do |n|
  top = 1 << (64 * (n - 1))
  limit = top << 64
  3.times do
    rhs = rng.rand((limit / 2)...limit)
    xs = [rng.rand(top...limit), -rng.rand(top...limit), top + 1, limit - 1]
    tests << ["square", rhs, xs, xs.map { |x| x * x }]
    tests << ["shl", rhs, xs, xs.map { |x| x << 13 }]
    ys = [rhs, rhs ^ 7, rhs ^ (top >> 1), rng.rand(top...limit)]
    tests << ["xor", rhs, ys, ys.map { |x| x ^ rhs }]
  end
end
%w[w llvm].each do |program|
  tests.each do |op, rhs, xs, expected|
    text, status = Open3.capture2(File.join(drivers, program), op, "4", rhs.to_s, *xs.map(&:to_s))
    raise "#{program} #{op} at #{rhs.bit_length} bits" unless status.success? && text.lines.first(4).map(&:chomp) == expected.map(&:to_s)
  end
  puts "#{program} matched Ruby on #{tests.size * 4} complete squares, shifts and XORs"
end
