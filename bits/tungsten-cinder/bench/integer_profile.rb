# frozen_string_literal: true

# Input for CINDER_TUNE_FILE. Branch controls compare forced branch
# (old_ns) with forced private store (cinder_ns) on identical data.
require "csv"

platform, path, guards = ARGV
abort "usage: integer_profile.rb macho|elf integer.csv [branches.csv]" unless %w[macho elf].include?(platform) && path
samples = Hash.new { |h, k| h[k] = [] }
CSV.foreach(path, headers: true) do |r|
  samples[r.fetch("name").tr("_", "-")] << Integer(r.fetch("ns")).fdiv(Integer(r.fetch("operations")))
end
if guards
  CSV.foreach(guards, headers: true) do |r|
    group = r.fetch("case") == "random" ? "data" : "stable"
    %w[old_ns cinder_ns].zip(%w[branch select]).each do |col, kind|
      samples["#{group}-#{kind}"] << Integer(r.fetch(col)).fdiv(Integer(r.fetch("iterations")))
    end
  end
end
samples.sort.each do |name, values|
  n = values.size
  abort "incomplete sweep for #{name}" if n < 12 || values.min <= 0
  values.sort!
  puts "#{platform}-#{name}=#{((values[(n - 1) / 2] + values[n / 2]) * 500_000).round}"
end
