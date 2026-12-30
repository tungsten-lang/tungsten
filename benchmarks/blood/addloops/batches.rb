# frozen_string_literal: true

# Each process runs the same sequence of batch sizes on the prior and
# current backend. Check the total and the entire input after each run.
require "open3"

prior, current = ARGV
abort "pass prior and current directories containing inc-cinder and inc-clang" unless current
programs = { "cinder" => [current, "cinder"], "clang" => [current, "clang"],
             "old_cinder" => [prior, "cinder"], "old_clang" => [prior, "clang"] }
count = 500_000
puts "case,round,order,iterations,steps,cinder_ns,clang_ns,old_cinder_ns,old_clang_ns,checksum"
(0..20).each do |round|
  %w[fresh borrowed carry].rotate(round).each do |kind|
    # The prior fresh loop executes all 500,000 steps on every call.
    reps = kind == "fresh" ? 128 : 8192
    seed = (1 << 4096) - (kind == "carry" ? 1 : 0)
    expected = 4.times.sum { |i| (seed + count + i) & 0xffffff } * (reps / 4)
    order = programs.keys.rotate(round)
    order.reverse! if (round / 4).odd?
    times = order.to_h do |backend|
      dir, name = programs.fetch(backend)
      out, status = Open3.capture2(File.join(dir, "inc-#{name}"), kind, count.to_s, reps.to_s)
      ns, check, value = out.split.map { |v| Integer(v) }
      raise "#{kind} #{backend} failed" unless status.success? && ns.positive? && check == expected && value == seed

      [backend, ns]
    end
    next if round.zero?

    puts [kind, round, order.join("/"), reps, count, *times.values_at(*programs.keys), expected].join(",")
  end
end
