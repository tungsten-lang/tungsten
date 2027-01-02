# frozen_string_literal: true

# Each trial sees only the default prelude and a single declaration.
# Count success only after replay in a fresh process without caches.
require_relative "../release"
require_relative "../replay"
require "json"
require "tmpdir"

ENV["SATORI_ROOT"] = File.expand_path("../../../..", __dir__)
ENV["SATORI_GC"] = "1"
abort "usage: ruby replay_sample.rb SATORI SAMPLE_JSON" unless ARGV.size == 2
binary, dataset = ARGV.map { |arg| File.expand_path(arg) }
release = SatoriRelease.new(binary)
rows = JSON.parse(File.read(dataset))
abort "duplicate targets" unless rows.map { |r| r.fetch("id") }.uniq.size == rows.size
Dir.mktmpdir do |dir|
  path = File.join(dir, "statement.sat")
  rows.each do |row|
    name = "sample_#{row.fetch('id')}"
    src = row.fetch("source")
    abort "invalid header" unless src.lines.size == 1 && src.start_with?("+ #{name} ") && !src.include?(":=")
    File.write(path, src)
    out, err, status = Open3.capture3(release.discovery, "prove", path)
    if status.success?
      abort "changed target #{name}" unless SatoriReplay.preserves?(src, out)
      File.write(path, out)
      checked, log, replay = Open3.capture3(release.checker, "--audit", "--no-cache", path)
      line = checked.lines.find { |entry| entry.start_with?("✓ #{name} :") }
      abort "#{name}: #{checked} #{log}" unless replay.success? && SatoriReplay.trusted?(line)
      row["proof"] = out.delete_prefix(src)
      row["result"] = "proved"
    elsif status.exitstatus == 1 && out.strip == "-- prove: open goals: #{name}"
      row["result"] = "open"
    else
      abort "#{name}: #{out} #{err}"
    end
    puts JSON.generate(row)
  end
end
