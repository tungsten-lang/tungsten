# frozen_string_literal: true

# Compare only Cinder processes so a long-running, allocation-heavy
# workload does not separate the two short measurements. Each executable
# occupies each position once per randomized five-round block.
require "open3"

labels = %w[smallwords loopgrid before late final]
abort "pass five Cinder executables in order: #{labels.join(' ')}" unless ARGV.size == labels.size
programs = labels.zip(ARGV).to_h
rng = Random.new(827)
count = 500_000
puts "round,order,iterations,#{labels.join(',')},checksum"
(0..40).each do |group|
  block = labels.shuffle(random: rng)
  (0...block.size).each do |i|
    order = block.rotate(i)
    times = order.to_h do |name|
      out, status = Open3.capture2(programs.fetch(name), "increment", count.to_s, "131", "a")
      ns, value = out.split.map { |word| Integer(word) }
      raise "wrong result from #{name}" unless status.success? && ns.positive? && value == (1 << 4096) + count

      [name, ns]
    end
    next if group.zero?

    round = (group - 1) * block.size + i + 1
    puts [round, order.join("/"), count, *times.values_at(*labels), ((1 << 4096) + count) % 1_000_000_007].join(",")
  end
end
