# frozen_string_literal: true

# Relink one module at each placement and vary only the executable path.
require "csv"
require "open3"

abort "Pass at least two executable paths" if ARGV.size < 2
puts CSV.generate_line(%w[round trips order] + ARGV)
rng = Random.new(909)
32.times do |i|
  [0, 500_000].shuffle(random: rng).each do |trips|
    order = ARGV.each_index.to_a.shuffle(random: rng)
    times = order.to_h do |index|
      out, status = Open3.capture2([ARGV.fetch(index), "probe"], "increment", trips.to_s, "131", "a")
      ns, result = out.split.map { |value| Integer(value) }
      raise ARGV[index] unless status.success? && result == (1 << 4096) + trips

      [index, ns]
    end
    puts CSV.generate_line([i + 1, trips, order.join("/"), *times.values_at(*ARGV.each_index)])
  end
end
