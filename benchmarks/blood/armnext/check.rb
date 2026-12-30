# frozen_string_literal: true

# Run after compiling the two specs with --release and TUNGSTEN_LL_DIR.
# Check the actual calls in each test function, ignoring declarations,
# unrelated callers and changes to the temporary numbers.
def function(ir, name)
  id = ir[/^@"w:#{Regexp.escape(name)}" = .*?ptr @(\w+)/, 1] or raise "missing #{name}"
  ir[/^define [^\n]*?@#{id}\(.*?^}/m] or raise "missing definition for #{name}"
end

abort "expected one LLVM IR directory per backend" if ARGV.empty?
ARGV.each do |dir|
  ir = File.read(File.join(dir, "bigint_power_word_spec.ll"))
  shifts = function(ir, "check_shift_counts")
  literals = shifts.scan(/(%\w+) = or i64 0, u0xfffa(\h{12})/).to_h
  calls = shifts.scan(/call i64 @w_bigint_shl(_limb)?\(i64 [^,]+, i64 ([^)]+)\)/)
  routes = calls.map { |suffix, operand| [literals[operand]&.hex || operand, !suffix.nil?] }
  expected = [[1, true], [64, false], [63, true], [0, false], ["%.k", false], [13, true]]
  raise "shift routes #{routes.inspect}" unless routes == expected

  ir = File.read(File.join(dir, "shift_reopen.ll"))
  body = function(ir, "shift_after_reopen")
  raise "reopened operator used a typed shift" if body.include?("@w_bigint_shl")
  raise "missing generic shift" unless body.include?("call i64 @__w_shl_fast(")

  ir = File.read(File.join(dir, "short_literal_append_spec.ll"))
  fills = function(ir, "byte_fill_edges").scan(/call i64 @w_strbuf_try_fill\(i64 [^,]+, i64 u0x(\h+)/)
  packed = fills.flatten.map(&:hex)
  raise "missing repeated byte or fused pair" unless packed == [0xfff90000000007a2, 0xfff9000000071714]

  puts "Verified literal, dynamic and reopened shifts, one-byte fill and fused pair in #{dir}"
end
