# frozen_string_literal: true

require "open3"

# Run with the release binary from crossover.w. Check every output limb
# against Ruby before alternating the two implementations on equal inputs.
exe = ARGV.fetch(0)
rng = Random.new(18)
puts "limbs,round,school_ns,split_ns"
(8..25).each do |limbs|
  width = limbs * 64
  inputs = Array.new(5) { (1 << (width - 1)) | rng.rand(1 << (width - 1)) }
  products = inputs.first(4).map { |x| x * inputs.last }
  words = products.flat_map { |v| (2 * limbs).times.map { |k| (v >> (k * 64)) & ((1 << 64) - 1) } }
  13.times do |i|
    times = {}
    [0, 1].rotate(i % 2).each do |variant|
      n = i.zero? ? 4 : 80_000
      output, status = Open3.capture2(exe, *[variant, limbs, n, *inputs].map(&:to_s))
      raise "failed at #{limbs}, #{variant}" unless status.success?

      lines = output.lines
      ns, checksum = lines.pop.split.map(&:to_i)
      raise "product mismatch at #{limbs}, #{variant}" if i.zero? && lines.map(&:to_i) != words
      raise "checksum mismatch" unless checksum == products.sum { |v| v & 0xffffff } * n / 4

      times[variant] = ns.fdiv(n).round(2)
    end
    puts [limbs, i, times[0], times[1]].join(",") unless i.zero?
  end
end
