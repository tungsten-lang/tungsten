#!/usr/bin/env ruby
# Recompute each percentile from a complete, ordered editor route.
class JumpProfile
  attr_reader :groups, :rows

  def initialize(text)
    @rows = text.lines.grep(/^(Jump|Pan|Hold) /).map do |line|
      route, *columns = line.split
      row = [route, *columns.map { |s| Float(s) }]
      raise "Invalid sample" unless [12, 14].include?(row.size) && row.drop(1).all? { |x| x.finite? && x >= 0 }
      raise "Upload budget" if row[8] > 2 || row[13].to_i > 32 * 1024 * 1024
      row
    end
    expected = [["Jump", 12, 20], ["Pan", 2, 72], ["Hold", 1, 24]].flat_map do |name, legs, frames|
      legs.times.flat_map { |leg| frames.times.map { |j| [name, leg, j] } }
    end
    raise "Incomplete route" unless rows.map { |r| r.take(3) } == expected
    @groups = rows.group_by(&:first)
    groups["First"] = groups["Jump"].select { |r| r[2].zero? }
    groups["Cold"] = groups["First"].select { |r| r[1] < 4 }
    groups["Landing"] = groups["First"].select { |r| r[1] >= 4 }
    groups["Repeat"] = groups["Jump"].select { |r| r[1] >= 4 }
    groups["All"] = rows
  end

  def metrics(name)
    group = groups.fetch(name)
    stats = (3..6).flat_map do |col|
      sorted = group.map { |r| r[col] }.sort
      [sorted[(group.size - 1) / 2], sorted[(group.size * 95 - 1) / 100]]
    end
    stats + [group.count { |r| r[3] > 16.67 }, group.sum { |r| r[8] }.to_i, group.sum { |r| r[12].to_i },
      group.sum { |r| r[7] } / 1e6]
  end

  def summary
    lines = ["Route    frames   wall p50 / p95   CPU p50 / p95    detail p50 / p95     GI p50 / p95  >16.67    built  reused  Mvoxels"]
    groups.each do |name, group|
      lines << format("%-8s %6d  %7.2f /%6.2f  %6.2f /%6.2f   %7.2f /%6.2f  %7.2f /%6.2f  %5d   %6d  %6d   %6.2f",
        name, group.size, *metrics(name))
    end
    lines.join("\n")
  end
end

if $PROGRAM_NAME == __FILE__
  abort "Pass one or more tests/jumps_bench.w logs" if ARGV.empty?
  ARGV.each do |file|
    puts file, JumpProfile.new(File.read(file)).summary
  end
end
