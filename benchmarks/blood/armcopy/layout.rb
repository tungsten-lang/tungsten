# frozen_string_literal: true

# Same IR, linker and large-function policy. Change only small-function padding.
require "csv"
require "open3"

abort "Supply the large-only link and the final link" unless ARGV.size == 2
rng = Random.new(8114)
names = %w[large_only current]
puts CSV.generate_line(%w[round trips order bytes] + names + %w[checksum])
lengths = (4...1024).step(16).to_a
(lengths.shuffle(random: rng) + lengths.shuffle(random: rng)).each_with_index do |n, i|
  [0, 1].shuffle(random: rng).each_with_index do |which, j|
    order = [which, 1 - which]
    [0, 500_000].shuffle(random: rng).each do |steps|
      expected = (1 << 4096) + steps
      times = order.to_h do |index|
        text, ok = Open3.capture2([ARGV[index], "a" * n], "increment", steps.to_s, "131", "a")
        ns, answer = text.split.map { |x| Integer(x) }
        raise names[index] unless ok.success? && ns.positive? && answer == expected

        [index, ns]
      end
      puts CSV.generate_line([2 * i + j + 1, steps, order.map { |k| names[k] }.join("/"), n,
                              times[0], times[1], expected % 1_000_000_007])
    end
  end
end
