# frozen_string_literal: true

# With n == 4, match.w prints complete results before the timed checksum.
# Use Ruby Integers for both checks, including negative low words.
require "open3"

def verify(exe, op, inputs, rhs = 1)
  raise "Need four operands" unless inputs.size == 4
  args = [op, "4", rhs.to_s, *inputs.map(&:to_s)]
  out, err, status = Open3.capture3(exe, *args)
  raise "#{exe} #{op} failed #{err}" unless status.success?

  values = inputs.map { |x| yield(x) }
  lines = out.lines(chomp: true)
  raise "#{exe} #{args} returned #{lines}" unless lines.take(4) == values.map(&:to_s)
  checksum = values.sum { |n| n & 0xffffff }
  raise "#{exe} #{args} checksum" unless Integer(lines.fetch(4).split.fetch(1)) == checksum
end

def check(exe)
  random = Random.new(991)
  counts = Hash.new(0)
  # Sweep the validation boundary and every position in a five-group seed.
  (1..100).each do |width|
    digits = random.rand(10**(width - 1)...10**width).to_s
    inputs = [digits, " \t-000#{digits}x", "9" * width + "_82", "+" + digits + "0"]
    verify(exe, "parse", inputs) { |s| s[/\A\s*([+-]?\d+)/, 1].to_i }
    counts[:parse] += 4
  end

  [2, 3, 4, 5, 8, 9, 15, 16, 17, 24, 25, 64].each do |words|
    limit = 1 << (64 * words)
    unit = limit >> 64
    half = limit >> 1
    full = limit - 1
    random_values = Array.new(4) { random.rand(half...limit) }
    [[half, -half, full, -full], random_values, random_values.map(&:-@)].each do |inputs|
      verify(exe, "shl", inputs) { |x| x << 13 }
      counts[:shl] += 4
    end

    # Cover equal and unequal top words, cancellation, one-word demotion,
    # incoming borrow, full carry propagation and mixed signs.
    [half + 1, full, random_values.first, -random_values.last].each do |rhs|
      [[rhs, rhs - 1, rhs + 1, -rhs], [half + unit, half - 1, full, -full], random_values].each do |inputs|
        verify(exe, "add", inputs, rhs) { |x| x + rhs }
        verify(exe, "sub", inputs, rhs) { |x| x - rhs }
        counts[:add] += 4
        counts[:sub] += 4
      end
    end
  end
  puts "#{File.basename(exe)} full results and checksums passed #{counts}"
end

programs = ARGV.empty? ? %w[w llvm].map { |name| File.expand_path("../../../build/blood/#{name}", __dir__) } : ARGV
programs.each { |exe| check(exe) }
