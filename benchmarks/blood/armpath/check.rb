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

ops = image.words("___w_bigint_xor_src")
raise "lost vector XOR" if ops.count { |w| (w & 0xffe0fc00) == 0x6e201c00 } < 8
raise "Q spills" if ops.any? { |w| (w & 0xff8003e0) == 0x3d8003e0 }
raise "lost top lane" unless ops.any? { |w| (w & 0xfffffc00) == 0x4e183c00 }

fill = Image.new(resident).words("_w:measure")
raise "lost paired stores" if fill.count { |w| (w & 0xffc00000) == 0xad000000 } < 4

loops = CSV.read(File.join(tables, "same-loops.csv"), headers: true)
counts = loops.to_h { |r| [[r.fetch("build"), r.fetch("arm")], Integer(r.fetch("stack"))] }
%w[add sub mul div rem xor].each do |name|
  before = counts.fetch(["none", name])
  after = counts.fetch(["final", name])
  raise "#{name} had #{before} stack accesses, now #{after}" unless after < before
end
puts "PASS runtime imports, cold caller, vector XOR, literal fill and six recycling loops"
