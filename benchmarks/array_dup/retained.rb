# Matched CRuby reference for retained.w. Keep every copy until verification.
CLOCK = Process.const_defined?(:CLOCK_MONOTONIC_RAW) ? Process::CLOCK_MONOTONIC_RAW : Process::CLOCK_MONOTONIC

def retained_copies(n, changes)
  source = Array.new(n, nil)
  source[0] = [42]
  source[n - 1] = 73
  copies = []
  i = 0
  start = Process.clock_gettime(CLOCK, :nanosecond)
  while i < 32
    copies.push(source.dup)
    i += 1
  end
  i = 0
  while i < changes
    copies[i][0] = i
    i += 1
  end
  ns = Process.clock_gettime(CLOCK, :nanosecond) - start
  raise "source mutated" if source[0][0] != 42
  raise "wrong identity" if copies.size != 32 || copies[0].equal?(copies[1])

  copies.each_with_index do |row, k|
    raise "missing element" if row.size != n || row[-1] != 73
    raise "wrong payload" unless k < changes ? row[0] == k : row[0].equal?(source[0])
  end
  ns
end

raise "run with --yjit" unless RubyVM::YJIT.enabled?

80.times { retained_copies(64, 8) }
[64, 256, 4096].each do |n|
  [0, 8, 32].each do |m|
    12.times do |i|
      ns = retained_copies(n, m)
      puts "#{n} #{m} #{ns}" if i >= 3
    end
  end
end
