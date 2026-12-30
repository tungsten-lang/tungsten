# frozen_string_literal: true

require "open3"

if (path = ENV["SCAN_IR"])
  ir = File.read(path)
  %w[count_primes scan_bytes other_arms].each do |name|
    symbol = ir[/^@"w:#{name}" = .*ptr @(\w+)$/, 1] or raise "missing #{name}"
    body = ir[/^define [^\n]*@#{symbol}\(.*?^}/m] or raise "missing body for #{name}"
    probe = body[/^bytes\.probe\.\d+:\n(.*?)^bytes\.single\.\d+:/m, 1]
    if name == "other_arms"
      raise "skipped observable misses" if probe
    else
      raise "missing scan for #{name}" unless probe && probe.scan("call i64 @llvm.cttz.i64").size == 2
      raise "must skip the scalar comparison on a miss" unless probe.match?(/br i1 .*label %while\.cond\./)
    end
  end
  puts "Verified Cinder byte probes and the scalar elsif path"
end

# The timed checksum only sees the low 24 bits. In four-input mode
# the suite drivers print the full results before starting the timer.
def run(exe, *args)
  stdout, status = Open3.capture2(exe, *args.map(&:to_s))
  raise "#{exe} #{args.first} failed" unless status.success?

  stdout.lines(chomp: true)
end

dir = ARGV.fetch(0) { File.expand_path("../../../build/blood", __dir__) }
random = Random.new(317)
xors = []
((8..49).to_a + [63, 64, 65, 127, 128, 129, 255, 256, 257]).each do |words|
  top = 1 << (words * 64 - 1)
  4.times do
    rhs = top | random.rand(top)
    pivot = 1 << (64 * (words - 8))
    xs = [rhs, rhs ^ 3, rhs ^ pivot, (top >> 1) | random.rand(top >> 1)]
    xors << [rhs, xs, xs.map { |x| (x ^ rhs).to_s }]
  end
end

# Count by trial division to keep the reference independent of the
# compiled strided store and the scan of the resulting byte array.
limits = (0..40).to_a + [47, 48, 49, 50, 97, 121, 122, 1000, 4095, 4096, 4097, 16_381]
primes = (2...limits.max).select { |n| (2..Integer.sqrt(n)).none? { |k| (n % k).zero? } }
programs = ARGV.size > 1 ? ARGV.drop(1) : %w[w llvm b]
programs.each do |program|
  exe = File.join(dir, program)
  xors.each_with_index do |(rhs, xs, expected), i|
    lines = run(exe, "xor", 4, rhs, *xs)
    raise "#{program} XOR group #{i}" unless lines.size == 5 && lines.first(4) == expected
  end
  limits.each do |n|
    count = Integer(run(exe, "sieve", n, 131, "a").last.split.fetch(1))
    raise "#{program} sieve #{n}" unless count == primes.count { |p| p < n }
  end
  puts "#{program} matched Ruby on #{4 * xors.size} full XORs and #{limits.size} sieve limits"
end
