# frozen_string_literal: true

# Run on saved --release output for an M3 Max. Pass the directory
# containing both match modules and the Clang increment module.
def symbol(ir, name)
  ir[/^@"w:#{Regexp.escape(name)}" = .*ptr @(\w+)$/, 1] or raise "missing alias for #{name}"
end

def body(ir, name)
  ir[/^define [^\n]*@#{symbol(ir, name)}\(.*?^}/m] or raise "missing #{name}"
end

def check_use(ir, caller, name, owned)
  result = caller[/^  (%\w+) = call i64 @#{symbol(ir, name)}\(/, 1] or raise "missing call to #{name}"
  use = caller.index("@__w_cast_i64_fast(i64 #{result})") or raise "missing word read of #{name}"
  release = /call void @__w_int_temp_release\(i64 [^,]+, i64 #{result},/
  releases = caller.enum_for(:scan, release).map { Regexp.last_match.begin(0) }
  if owned
    raise "expected one release of #{name} after the read" unless releases.one? && releases.first > use
  elsif releases.any?
    raise "borrowed return was released"
  end
end

dir = ARGV.fetch(0)
inc = File.read(File.join(dir, "increment.ll"))
fresh = body(inc, "fresh")
flush = fresh.split(/^sc\.end\.\d+:/).last
raise "boxed counted partial" if flush.include?("@w_int(")
raise "missing raw flush" unless flush.include?("@w_bigint_add_small_mut(")
bench = body(inc, "bench")
check_use(inc, bench, "fresh", true)
check_use(inc, bench, "borrowed", false)
puts "Checked raw flush and lifetime of private and borrowed results"

ARGV.drop(1).each do |path|
  spec = File.read(path)
  %w[returned_increment counted_carry mixed_increment].each do |name|
    method = body(spec, name)
    add = method[/^  (%\w+) = call i64 @w_bigint_add_small_mut\(/, 1] or raise "missing counted sum in #{name}"
    sealed = method.include?("@__w_int_result_seal(i64 #{add},")
    raise "wrong ownership for #{name}" unless sealed == (name != "mixed_increment")
  end
  puts "Checked private, carry and alternate return paths in #{path}"
end

clang = File.read(File.join(dir, "clang.ll"))
cinder = File.read(File.join(dir, "match.ll"))
raise "missing Clang reduction" unless body(clang, "other").include?("@__w_array_byte_sum_fast(")
raise "missing vector sums" unless clang.scan(/call .*@llvm\.aarch64\.neon\.udot\./).size >= 4
raise "missing fallback" unless clang.include?("call i64 @w_array_byte_sum(")
raise "missing Cinder reduction" unless body(cinder, "other").include?("@w_array_byte_sum(")
raise "LLVM-only intrinsics in Cinder" if cinder.include?("@llvm.aarch64.neon.udot.")
puts "Checked M3 Max reduction and portable fallback in IR"
