# frozen_string_literal: true

# Use the same programs as the timer, but compare the complete quotient
# with a separate implementation. Tungsten's slash truncates toward zero.
require "open3"

def output(path, *args)
  text, status = Open3.capture2(path, *args.map(&:to_s))
  raise "#{path} #{args.first} failed" unless status.success?

  text.lines
end

def check_ir(file)
  ir = File.read(file)
  function = lambda do |name|
    symbol = ir[/^@"w:#{name}" = .*ptr @(\w+)/, 1] or raise "missing #{name} in #{file}"
    ir[/^define [^\n]+@#{symbol}\(.*?^}/m] or raise "no body for #{name}"
  end
  counted = function.call("counted_range")
  raise "unbounded delta" unless counted.match?(/icmp ule i64 %\w+, 2$/) && counted.include?("@w_bigint_loop_add(")
  raise "lost integer guard" unless function.call("count_unknown").match?(/icmp eq i64 %\w+, 32765$/)
  raise "combined an observable loop" if function.call("observe_count").match?(/icmp eq i64 %\w+, 32765$/)

  puts "#{file} has a bounded batch, a receiver guard and an observable scalar loop"
end

dir = ARGV.shift || File.expand_path("../../../build/blood", __dir__)
ARGV.each { |file| check_ir(file) }
%w[w llvm].each do |name|
  exe = File.join(dir, name)
  [-1, 0, 1, 2, 17, 499_999, 500_000, 500_001].each do |n|
    actual = Integer(output(exe, "increment", n, 131, "a").last.split.fetch(1))
    raise "#{name} count #{n}" unless actual == (1 << 4096) + [n, 0].max
  end
  rng = Random.new(35_621)
  count = 0
  [2, 3, 8, 16, 64, 256].each do |limbs|
    unit = 1 << (64 * (limbs - 1))
    cutoff = 1 << 31
    [cutoff - 1, cutoff, cutoff + 1, 1 << 63, (1 << 64) - 1, rng.rand(cutoff...(1 << 64))].each do |high|
      [1, unit - 1, rng.rand(unit)].each do |tail|
        d = high * unit + tail
        limit = (unit << 64) - 1
        q = limit / d
        edge = q * d
        xs = [edge - 1, -edge, [edge + 1, limit].min, -rng.rand(unit..limit)]
        [d, -d].each do |denominator|
          actual = output(exe, "div", 4, denominator, *xs).first(4).map { |v| Integer(v) }
          expected = xs.map { |x| (x.abs / d) * (x.negative? == denominator.negative? ? 1 : -1) }
          raise "#{name} #{limbs} limbs #{high} leading word" unless actual == expected

          count += xs.size
        end
      end
    end
  end
  puts "#{name} passed 8 increment checks and #{count} full quotient checks"
end
