# frozen_string_literal: true

# Compare the same 400,000 appends on all three working releases in
# one session. Rotate the order so each binary occupies each position
# once every seven rounds. All programs time the writes internally.
require "csv"
require "open3"

abort "expected three release directories in chronological order" unless ARGV.size == 3
entries = %w[earlier previous current].zip(ARGV).flat_map do |version, dir|
  %w[cinder clang].map { |backend| ["#{version}_#{backend}", [dir, backend]] }
end.to_h
entries["blood"] = [ARGV.last, "blood"]

n = 400_000
rng = Random.new(835)
groups = { "append" => 1, "pairs" => 2 }
puts CSV.generate_line(%w[case round order iterations] + entries.keys + %w[checksum])
base = nil
(0..350).each do |round|
  index = (round - 1) % entries.size
  base = entries.keys.shuffle(random: rng) if round <= 1 || index.zero?
  order = base.rotate(index)
  groups.to_a.shuffle(random: rng).each do |group, copies|
    times = order.to_h do |key|
      dir, bin = entries.fetch(key)
      out, status = Open3.capture2(File.join(dir, group, bin), "1", (n / copies).to_s)
      ns, sum = out.split.map { |x| Integer(x) }
      raise "#{group} #{key}" unless status.success? && ns.positive? && sum == n + 3 * 97

      [key, ns]
    end
    next if round.zero?

    puts CSV.generate_line([group, round, order.join("/"), n, *times.values_at(*entries.keys), n + 3 * 97])
  end
end
