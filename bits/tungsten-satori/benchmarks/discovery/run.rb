# frozen_string_literal: true

# Run the same statements with bare auto, then search, then audit the
# printed script in a new process. Only the audit bypasses module caches.
require "open3"
require "tmpdir"

ENV["SATORI_ROOT"] = File.expand_path("../../../..", __dir__)
ENV["SATORI_GC"] = "1"
satori = File.expand_path(ARGV.first || File.join(__dir__, "../../bin/satori"))
abort "usage: ruby run.rb [release-satori]" unless ARGV.size <= 1 && File.executable?(satori)

def run(*args)
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  out, err, status = Open3.capture3(*args)
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  abort "#{args.last} failed\n#{err}\n#{out}" unless [0, 1].include?(status.exitstatus)
  [out, status.success?, elapsed]
end

src = %w[series eisenstein modular fourier].map { |file| File.read(File.join(__dir__, "#{file}.sat")) }.join("\n")
names = src.scan(/^\+ (problem\.\w+)/).flatten
controls = File.join(__dir__, "controls.sat")
invalid = File.read(controls).scan(/^\+ (reject\.\w+)/).flatten
abort "unexpected problem set" unless names.uniq.size == 13 && invalid.uniq.size == 5
Dir.mktmpdir("satori-discovery") do |dir|
  path = File.join(dir, "problems.sat")
  # These fixtures use one paragraph per bare declaration.
  baseline = src.split(/\n\n+/).map { |p| p.start_with?("+ ") ? "#{p.rstrip}\n  auto" : p }.join("\n\n")
  File.write(path, baseline + "\n")
  out, ok = run(satori, path)
  solved = out.scan(/^✓ (problem\.\w+) /).flatten
  missed = out.scan(/^✗ line \d+ \(theorem (problem\.\w+)\): line \d+: auto failed/).flatten
  abort out unless ok == missed.empty? && (solved + missed).sort == names.sort
  puts "Bare auto solved #{solved.size}/#{names.size}"

  File.write(path, src)
  proof, ok, elapsed = run(satori, "prove", path)
  abort proof unless ok && proof.scan(/^\+ (problem\.\w+)/).flatten == names
  witnesses = proof.scan(/^  use /).size
  abort "missing synthesized witnesses" unless witnesses == 6
  puts "Discovery solved #{names.size}/#{names.size} with #{witnesses} witnesses in #{elapsed.round(3)} s"

  out, ok, elapsed = run(satori, "prove", controls)
  abort out unless !ok && out.strip == "-- prove: open goals: #{invalid.join(", ")}"
  puts "Left all #{invalid.size} controls open in #{elapsed.round(3)} s"

  File.write(path, proof)
  out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
  abort out unless ok && out.scan(/^✓ (problem\.\w+) /).flatten == names
  puts "Replayed #{names.size} proofs in #{elapsed.round(3)} s"
end
