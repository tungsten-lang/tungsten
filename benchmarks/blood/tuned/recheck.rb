# frozen_string_literal: true

# Longer paired trials against the two saved Cinder releases. Rotate all
# five binaries through each position and leave the warmup out of the CSV.
require "open3"

CURRENT = File.expand_path("../../../build/blood", __dir__)
PRE = ENV.fetch("PRE_REGRESSION")
OLD = ENV.fetch("BASELINE")
NAMES = %w[pre old cinder clang blood].freeze

def compare(label, programs, count, args, expected)
  (0..15).each do |round|
    order = (0...NAMES.length).to_a.rotate(round)
    order.reverse! if ((round - 1) / NAMES.length).odd?
    times = Array.new(NAMES.length)
    order.each do |i|
      out, status = Open3.capture2(programs.fetch(i), *args.map(&:to_s))
      ns, checksum = out.lines.last.split.map { |n| Integer(n) }
      unless status.success? && ns.positive? && checksum == expected
        raise "#{label} #{NAMES[i]} returned #{out.inspect}, expected #{expected}"
      end
      times[i] = ns
    end
    puts [label, round, count, *times, expected].join(",") if round.positive?
  end
end

puts ["case", "round", "iterations", *NAMES.map { |k| "#{k}_ns" }, "checksum"].join(",")
main = ["#{PRE}/w", "#{OLD}/w", "#{CURRENT}/w", "#{CURRENT}/llvm", "#{CURRENT}/b"]
controls = [PRE, OLD, CURRENT].map { |root| "#{root}/controls/cinder" }
controls += %w[clang blood].map { |name| "#{CURRENT}/controls/#{name}" }
%w[map sparse mixed].each do |op|
  n = op == "map" ? 12_000_000 : 4_000_000
  state = 131
  expected = n.times.sum do
    state = (state * 1_664_525 + 1_013_904_223) & 2_147_483_647
    key = state >> 19
    131 * (op != "mixed" ? key : key.even? ? key / 2 : 0)
  end
  compare(op, op == "map" ? main : controls, n, [op, n, 131, "a"], expected)
end

[["shl", 256, 2_500_000], ["shl", 1024, 2_500_000], ["shl", 4096, 1_000_000],
 ["rem", 1024, 800_000], ["rem", 4096, 400_000], ["rem", 16_384, 100_000]].each do |op, bits, n|
  width = op == "rem" ? bits - 32 : bits
  rng = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | rng.rand(1 << (bits - 2)) }
  y = (2 << (width - 2)) | rng.rand(1 << (width - 2)) | 1
  expected = xs.sum { |x| (op == "shl" ? x << 13 : x % y) & 0xffffff } * (n / 4)
  compare([op, bits, width].join("-"), main, n, [op, n, y, *xs], expected)
end

if ENV["ALLOCATED"] == "1"
  n = 5_000_000
  compare("increment", main, n, ["increment", n, 131, "a"], (1 << 4096) + n)
  bits = 65_536
  rng = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | rng.rand(1 << (bits - 2)) }
  y = (2 << (bits - 2)) | rng.rand(1 << (bits - 2)) | 1
  n = 800
  expected = xs.sum { |x| (x * y) & 0xffffff } * (n / 4)
  compare("mul-65536-65536", main, n, ["mul", n, y, *xs], expected)
end
