# frozen_string_literal: true

require "open3"

def body(ir, name)
  sym = ir[/^@"w:#{Regexp.escape(name)}" = .*ptr @(\w+)$/, 1] or raise "missing alias for #{name}"
  ir[/^define [^\n]*@#{sym}\(.*?^}/m] or raise "missing #{name}"
end

def check_seed(fn, private_seed)
  marker = fn[/call i64 @w_bigint_loop_add\(i64 %\w+, i64 %\w+, i64 (%\w+)\)/, 1]
  raise "missing loop add" unless marker

  source = fn[/^  #{marker} = (.*)$/, 1] or raise "missing seed"
  expected = private_seed ? source == "or i64 0, u0xfffa000000000000" : source.start_with?("load i64,")
  raise "unexpected seed #{source}" unless expected
  raise "release used a different seed" unless fn.include?("@__w_value_release_loop_fast(i64 0, i64 #{marker},")
end

def verify(path, args)
  output, status = Open3.capture2(path, *args.map(&:to_s))
  raise "#{path} #{args.first} failed" unless status.success?

  output.lines(chomp: true)
end

dir = ARGV.fetch(0) { File.expand_path("../../../build/blood", __dir__) }
%w[w llvm].each do |exe|
  path = File.join(dir, exe)
  rng = Random.new(2718)
  checks = 0
  [5, 7, 9, 15, 17, 23, 24, 25, 26, 31, 32, 33, 63, 64, 65, 129].each do |n|
    limit = 1 << (64 * n)
    high = limit >> 64
    4.times do
      rhs = rng.rand(high...limit)
      lhs = [limit - 1, high, rng.rand(high...limit), rng.rand(high...limit)]
      [rhs, -rhs, limit - 1].each do |b|
        inputs = lhs.dup
        inputs[-1] = -inputs[-1]
        expected = inputs.map { |a| a + b }
        rows = verify(path, ["add", 4, b, *inputs])
        raise "#{exe} wrong sum at #{n} words" unless rows.first(4) == expected.map(&:to_s)
        raise "wrong checksum" unless Integer(rows.last.split.fetch(1)) == expected.sum { |x| x & 0xffffff }

        checks += inputs.size
      end
    end
  end
  [-4, 0, 1, 2, 3, 17, 500_000, 4_000_000].each do |n|
    answer = verify(path, ["increment", n, 131, "a"]).last.split.fetch(1)
    raise "#{exe} count #{n}" unless Integer(answer) == (1 << 4096) + [0, n].max
  end
  puts "#{exe} passed #{checks} full sums and 8 counts"
end

if (path = ENV["M3_MAX_IR"])
  ir = File.read(path)
  check_seed(body(ir, "other"), true)
  generic = body(ir, "__bigint_add_equal_generic_raw")
  raise "missing fused carry path" unless generic.include?("@w_bigint_add_equal_wide_raw(")
  puts "Verified wide add and ownership of a freshly shifted seed"
end
if (path = ENV["BATCH_IR"])
  ir = File.read(path)
  fresh = body(ir, "fresh")
  raise "missing reduction" unless fresh.include?("sc.batch.") && fresh.include?("icmp ule i64")
  raise "missing overflow fallback" unless fresh.include?("@llvm.sadd.with.overflow.i64")
  check_seed(body(ir, "borrowed"), false)
  puts "Verified counted reduction, overflow guard and borrowed seed"
end

ARGV.drop(1).each do |path|
  ir = File.read(path)
  check_seed(body(ir, "shifted_seed"), true)
  check_seed(body(ir, "aliased_seed"), false)
  puts "Verified private and shared shifted seeds in #{path}"
end
