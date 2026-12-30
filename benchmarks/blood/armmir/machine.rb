# frozen_string_literal: true

# Keep a control built through the normal Tungsten CLI alongside direct
# Cinder links of the same module. Reuse run.rb's operand, result and
# checksum checks. Relabel its two historical columns as the two settings.
require "csv"
require "fileutils"
require "open3"
require "tmpdir"

release, off, on = ARGV.map { |dir| File.expand_path(dir) }
abort "supply release, off and on directories" unless on
%w[match flow].zip(%w[w flow/cinder]).each do |name, file|
  raise "different symbol layout" unless FileUtils.compare_file("#{on}/#{name}.map", "#{release}/#{file}.map")
end

Dir.mktmpdir("tungsten-machine-") do |dir|
  FileUtils.mkdir_p("#{dir}/benchmarks/blood")
  FileUtils.mkdir_p("#{dir}/build")
  FileUtils.mkdir_p("#{dir}/switch")
  File.symlink(release, "#{dir}/build/blood")
  File.symlink("#{off}/match", "#{dir}/switch/w")
  File.symlink("#{on}/match", "#{dir}/switch/llvm")
  runner = "#{dir}/benchmarks/blood/run.rb"
  FileUtils.cp(File.join(__dir__, "../run.rb"), runner)
  env = { "BASELINE" => "#{dir}/switch", "BASELINE_LLVM" => "1", "DIVISORS" => nil,
          "RUNS" => "30", "MS" => "12",
          "FILTER" => "^(mul-(128|256)-|mul-1024-63|square-(128|256)-|parse-256-|div-1024-512|shl-1024-|xor-1024-|pow5-256-)" }
  log, errors, status = Open3.capture3(env, RbConfig.ruby, runner)
  abort errors unless status.success?

  rows = CSV.parse(log, headers: true)
  raise "cases" unless rows.group_by { |r| r["case"] }.values.map(&:size) == [30] * 10

  labels = { "old" => "off", "old_llvm" => "on" }
  puts CSV.generate_line(rows.headers.map { |h| h.sub(/\Aold_llvm_ns$/, "on_ns").sub(/\Aold_ns$/, "off_ns") })
  rows.each do |row|
    row["order"] = row["order"].split("/").map { |n| labels.fetch(n, n) }.join("/")
    puts CSV.generate_line(row.fields)
  end
end
