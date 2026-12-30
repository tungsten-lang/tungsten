# frozen_string_literal: true

require "open3"

before, after, blood = ARGV
abort "pass the previous and current driver directories and the Blood binary" unless blood
programs = {
  "cinder" => File.join(after, "inc-cinder"), "clang" => File.join(after, "inc-clang"),
  "blood" => blood, "old_cinder" => File.join(before, "inc-cinder"), "old_clang" => File.join(before, "inc-clang")
}
puts "case,round,order,iterations,steps,cinder_ns,clang_ns,blood_ns,old_cinder_ns,old_clang_ns,checksum"
count = 500_000
reps = 128
expected = reps.times.sum { |i| (count + (i & 3)) & 0xffffff }
(0..5).each do |round|
  order = programs.keys.rotate(round)
  times = order.to_h do |backend|
    output, status = Open3.capture2(programs.fetch(backend), "fresh", count.to_s, reps.to_s)
    ns, total, seed = output.split.map { |v| Integer(v) }
    raise "#{backend} failed" unless status.success? && ns.positive? && total == expected && seed == 1 << 4096

    [backend, ns]
  end
  next if round.zero?

  puts ["fresh", round, order.join("/"), reps, count, *times.values_at(*programs.keys), expected].join(",")
end
