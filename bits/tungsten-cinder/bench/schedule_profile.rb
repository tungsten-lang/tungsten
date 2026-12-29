# frozen_string_literal: true

# Summarize one or more checked schedule.rb sweeps from the target CPU.
# Weight the two working sets equally. Each sample visits 2^22 words.
require "csv"

platform = ARGV.shift
abort "usage: schedule_profile.rb macho|elf schedule.csv [...]" unless %w[macho elf].include?(platform) && ARGV.any?

samples = Hash.new { |h, k| h[k] = [] }
ARGV.each do |path|
  CSV.foreach(path, headers: true) do |r|
    next if r["name"].start_with?("order_")
    ns = Integer(r.fetch("ns"))
    abort "invalid timing" unless ns.positive?
    samples[[r.fetch("name"), Integer(r.fetch("words"))]] << ns
  end
end
lines = %w[sum xor].product(%w[ldp ldr], [1, 2, 4]).map do |op, load, ahead|
  name = "#{op}_#{load}_#{ahead}"
  medians = [4096, 65_536].map do |words|
    times = samples.fetch([name, words]).sort
    n = times.size
    abort "incomplete sweep for #{name}" if n < 12
    (times[(n - 1) / 2] + times[n / 2]) / 2.0
  end
  cost = (medians.sum * 1_000_000 / (2 * 4_194_304)).round
  "#{platform}-#{op}-#{load}-#{ahead}=#{cost}"
end
puts lines
