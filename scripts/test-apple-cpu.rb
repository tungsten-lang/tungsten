# frozen_string_literal: true

# Run with ruby scripts/test-apple-cpu.rb after bootstrapping on Apple Silicon.
# Use the real driver, runtime and shared caches. Only execute the native binary.
require "open3"
require "tmpdir"

unless RUBY_PLATFORM.match?(/arm64-darwin/)
  puts "Skipping Apple Silicon code generation on #{RUBY_PLATFORM}"
  exit
end

root = File.expand_path("..", __dir__)
compiler = File.join(root, "bin/tungsten-compiler")
host_cssc = IO.popen(%w[sysctl -in hw.optional.arm.FEAT_CSSC], &:read).strip == "1"

Dir.mktmpdir("tungsten-apple-cpu") do |dir|
  File.symlink(File.join(root, "languages"), File.join(dir, "languages"))
  source = File.join(dir, "cpu.w")
  File.write(source, <<~W)
    use core/bit_ops
    use ./languages/js/arm64

    fn bits64(x) (u64) i64
      BitOps.trailing_zeros_u64(x) + BitOps.count_ones_u64(x)

    fn bits32(x) (u32) i64
      BitOps.trailing_zeros_u32(x) + BitOps.count_ones_u32(x)

    << bits64(argv().size ## u64)
    << bits32(argv().size ## u32)
    a = JS:A64.new()
    a.ctz_w(8, 9)
    a.ctz_x(10, 11)
    i = 0
    while i < a.len
      << a.buf[i]
      i += 1
    # Six by three and eight by four limbs, with a one-limb remainder.
    [190, 254].each ->(n)
      b = (1 << n) + 3
      v = b * b + 1
      << v % b
      << (v / b == b)
  W

  exe = File.join(dir, "probe")
  ll = "#{exe}.ll"
  env = { "TUNGSTEN_ROOT" => root, "TUNGSTEN_LL_PATH" => ll, "TUNGSTEN_RUNTIME_ARCHIVE" => nil }
  { "apple-m5" => true, "apple-m3" => false, "apple-m6" => true,
    "apple-m5+nocssc" => false, "native" => host_cssc }.each do |cpu, cssc|
    target = cpu == "native" ? ["--native"] : ["--cpu", cpu]
    system(env, compiler, "compile", "--cinder", "--release", *target, source, "--out", exe, exception: true)
    # Check raw words because older otool versions cannot disassemble CSSC.
    text, status = Open3.capture2("otool", "-t", exe)
    raise "cannot read #{exe}" unless status.success?
    words = text.scan(/\b[0-9a-f]{8}\b/).map(&:hex)
    opcodes = words.map { |op| op & 0xfffffc00 }.uniq
    { ctz_w: 0x5ac01800, ctz_x: 0xdac01800, cnt_w: 0x5ac01c00, cnt_x: 0xdac01c00 }.each do |name, op|
      raise "#{cpu} has wrong #{name} selection" unless opcodes.include?(op) == cssc
    end
    raise "#{cpu} has wrong UMIN selection" unless words.any? { |op| (op & 0x7ffc0000) == 0x11cc0000 } == cssc
    unless cssc
      # RBIT, CLZ, CNT.8B and ADDV.8B
      raise "#{cpu} missing fallback" unless ([0xdac00000, 0xdac01000, 0x0e205800, 0x0e31b800] - opcodes).empty?
    end

    # The JS assembler emits instructions later. Its CTZ encoding constants
    # must already have been selected or eliminated by the compiler.
    ir = File.read(ll)
    %w[5ac01800 dac01800].each do |encoding|
      raise "#{cpu} has wrong JS emitter" unless ir.include?("u0xfffa0000#{encoding}") == cssc
    end
    if cpu == "native"
      encodings = cssc ? [0x5ac01928, 0xdac0196a] : [0x5ac00128, 0x5ac01108, 0xdac0016a, 0xdac0114a]
      output, status = Open3.capture2(exe)
      expected = [64, 32, *encodings, 1, true, 1, true].map(&:to_s)
      raise "native probe failed: #{output}" unless status.success? && output.lines.map(&:strip) == expected
    end
    puts "#{cpu} passed"
  end
end
