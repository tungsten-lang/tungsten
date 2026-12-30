# frozen_string_literal: true

# Static checks on the matched M3 Max release. No timing thresholds.
require "csv"

release, resident = ARGV
abort "Usage: ruby check.rb RELEASE_DIR CINDER_RESIDENT_EXE [TABLES_DIR]" unless resident
tables = ARGV.fetch(2, __dir__)

class Image
  def initialize(binary)
    @bytes = File.binread(binary)
    raise "expected little-endian Mach-O" unless @bytes.unpack1("V") == 0xfeedfacf

    @symbols = File.readlines("#{binary}.map").to_h do |line|
      pc, size, name = line.split(" ", 3)
      [name.strip, [pc.hex - 0x100000000, size.hex]]
    end
  end

  def span(name)
    @symbols.fetch(name)
  end

  # Branch displacements are relative to the call, in units of four bytes.
  def destinations(name)
    start, = span(name)
    words(name).each_with_index.filter_map do |word, index|
      next unless (word & 0xfc000000) == 0x94000000

      delta = ((word & 0x03ffffff) ^ 0x02000000) - 0x02000000
      start + 4 * (index + delta)
    end
  end

  def words(name)
    offset, len = span(name)
    raise name unless offset >= 0 && len.positive? && (len % 4).zero? && offset + len <= @bytes.size

    @bytes.byteslice(offset, len).unpack("V*")
  end
end

image = Image.new(File.join(release, "w"))
image.span("___cinder_rt.w_zero_division")
start, length = image.span("_w:other")
raise "split cold caller" if length <= 16_384 && start % 16_384 + length > 16_384

accumulate = image.words("_w:other").any? do |word|
  dst = word & 31
  (word & 0xffe0fc00) == 0x4ee08400 && dst.between?(8, 15) && ((word >> 5) & 31) == dst
end
raise "missing saved-register sum" unless accumulate

calls = image.destinations("_w:big_ops")
%w[+ - * / %].each do |op|
  entry, = image.span("_w:BigInt##{op}__ovl_BigInt")
  raise "indirect route to #{op}" unless calls.count(entry) >= 2
end

ops = image.words("___w_bigint_xor_src")
raise "missing paired vector loads" if ops.count { |w| (w & 0xffc00000) == 0xad400000 } < 10
raise "missing paired vector stores" if ops.count { |w| (w & 0xffc00000) == 0xad000000 } < 5
raise "lost vector XOR" if ops.count { |w| (w & 0xffe0fc00) == 0x6e201c00 } < 8
raise "Q spills" if ops.any? { |w| (w & 0xff8003e0) == 0x3d8003e0 }
raise "lost top lane" unless ops.any? { |w| (w & 0xfffffc00) == 0x4e183c00 }

fill = Image.new(resident).words("_w:measure")
raise "lost paired stores" if fill.count { |w| (w & 0xffc00000) == 0xad000000 } < 4

divide = image.words("_w:BigInt#/__ovl_BigInt")
frame = divide.index(0xa9bf7bfd)
raise "expected a guarded slow frame" unless frame && frame.positive?
prefix = divide.take(frame)
raise "missing fast tail branch" unless prefix.any? { |word| (word & 0xfc000000) == 0x14000000 }
raise "fast path has a call" if prefix.any? { |word| (word & 0xfc000000) == 0x94000000 }

loops = CSV.read(File.join(tables, "loops.csv"), headers: true)
current = loops.select { |row| row["build"] == "current" }.to_h { |row| [row["arm"], Integer(row["stack"])] }
%w[add sub mul square div rem xor shl pow5 parse format].each do |op|
  raise "stack access in #{op}" unless current.fetch(op).zero?
end
raise "extra read scratch traffic" unless current.fetch("read") == 2

clang = File.read(File.join(release, "append", "clang-ir", "literal.ll"))
cinder = File.read(File.join(release, "append", "cinder-ir", "literal.ll"))
helper = clang[/define private i64 @__w_strbuf_byte_fast\(.*?^\}/m]
raise "missing inline fill" unless helper && clang.include?("call i64 @__w_strbuf_byte_fast(")
raise "lost memset" unless helper.include?("call void @llvm.memset.p0.i64(")
raise "lost slow path" unless helper.include?("call i64 @w_strbuf_try_fill(")
raise "changed Cinder fill" if cinder.include?("@__w_strbuf_byte_fast")
puts "PASS runtime imports, cold caller, saved sum, direct calls, paired vector XOR, literal fills, guarded division and 12 loops"

{ "flow-4" => 4, "flow" => 15, "flow-25" => 25 }.each do |name, shift|
  switch = Image.new(File.join(release, name, "cinder"))
  pc, = switch.span("_w:measure")
  # UBFX of the sparse key, ignoring register assignments.
  extract = 0xd3400000 | (shift << 16) | ((shift + 5) << 10)
  offset = switch.words("_w:measure").index { |word| (word & 0xfffffc00) == extract }
  raise "sparse loop alignment #{name}" unless offset && ((pc + offset * 4) % 32).zero?
end
puts "PASS linked sparse switch alignment at all three shifts"
