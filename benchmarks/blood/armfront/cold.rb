# frozen_string_literal: true

# Isolate startup work in the same executable. Increment with zero trips
# constructs exactly the same shifted seed as the counted loop.
require "csv"
require "open3"

prior, current = ARGV
programs = { "prior_cinder" => "#{prior}/w", "prior_clang" => "#{prior}/llvm",
             "cinder" => "#{current}/w", "clang" => "#{current}/llvm" }
work = [["fib", 0, 0], ["factorial", 0, 1], ["increment", 0, 1 << 4096],
        ["increment", 1, (1 << 4096) + 1], ["increment", 500_000, (1 << 4096) + 500_000]]
rng = Random.new(150)
puts CSV.generate_line(["case", "round", "order", *programs.keys, "checksum"])
32.times do |index|
  work.shuffle(random: rng).each do |name, trips, expected|
    order = programs.keys.rotate(index)
    order.reverse! if (index / 4).odd?
    times = order.to_h do |key|
      out, status = Open3.capture2([programs[key], "probe"], name, trips.to_s, "131", "a")
      ns, value = out.split.map { |x| Integer(x) }
      raise "#{name} #{key}" unless status.success? && value == expected

      [key, ns]
    end
    puts CSV.generate_line(["#{name}-#{trips}", index + 1, order.join("/"), *times.values_at(*programs.keys),
                            expected % 1_000_000_007])
  end
end
