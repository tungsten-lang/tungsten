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

fixtures = %w[numerators weights refinement recursive series eisenstein modular fourier inversion invention synthesis]
src = fixtures.map { |file| File.read(File.join(__dir__, "#{file}.sat")) }.join("\n")
names = src.scan(/^\+ (problem\.\w+)/).flatten
controls = File.join(__dir__, "controls.sat")
invalid = File.read(controls).scan(/^\+ (reject\.\w+)/).flatten
abort "unexpected problem set" unless names.size == 41 && names.uniq == names && invalid.size == 15 && invalid.uniq == invalid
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
  choices = proof.scan(/^  use (.+)$/).flatten
  functions = choices.count { |line| line.match?(/^(?:\d+, )*fun /) }
  exponents = choices.sum { |line| line[/\A(?:\d+, )*/].count(",") }
  witnesses = choices.size + exponents
  cuts = proof.scan(/^ +have /).size
  abort "missing synthesized witnesses" unless witnesses == 31 && functions == 17 && exponents == 8
  abort "missing recursive proofs" unless cuts >= 15 && proof.match?(/^      have /)
  puts "Discovery solved #{names.size}/#{names.size} in #{elapsed.round(3)} s"
  puts "Found #{witnesses} witnesses including #{functions} functions, and #{cuts} intermediate lemmas"

  out, ok, elapsed = run(satori, "prove", controls)
  abort out unless !ok && out.strip == "-- prove: open goals: #{invalid.join(", ")}"
  puts "Left all #{invalid.size} controls open in #{elapsed.round(3)} s"

  # Both versions of each packing problem must precede the first
  # import. Compare their witnesses only after synthesis has finished.
  before_imports = proof.split(/^import /, 2).first
  solutions = before_imports.split(/(?=^\+ )/).to_h do |part|
    [part[/^\+ problem\.(\w+)/, 1], part[/^  use (.+)$/, 1]]
  end
  comparisons = []
  [[8, "five", 1, 5, 2], [24, "seven", 2, 7, 10]].each do |dimension, label, pole, degree, weight|
    form = solutions.fetch("weight_#{label}")
    d, w, residual = solutions.fetch("cusp_#{pole}").split(", ", 3)
    abort "wrong scaling for #{dimension}" unless [d, w] == [degree.to_s, weight.to_s]
    comparisons << <<~SAT
      + check.psi#{dimension} (x y : ℝ) : (#{form}) x y = packing.psi#{dimension} x y
        unfold packing.psi#{dimension}
        ring

      + check.cusp#{dimension} (x y : ℝ) : x^#{2*pole+1} * ((#{residual}) x y) = packing.psi#{dimension} x y
        unfold packing.psi#{dimension}
        ring
    SAT
    puts "Dimension #{dimension} recovered degree #{d} and modular weight −#{w}"
  end
  File.write(path, ([proof] + comparisons).join("\n"))
  out, ok, elapsed = run(satori, "--audit", "--no-cache", path)
  abort out unless ok && out.scan(/^✓ (problem\.\w+) /).flatten == names &&
                   out.scan(/^✓ (check\.\w+) /).flatten == %w[check.psi8 check.cusp8 check.psi24 check.cusp24]
  puts "Replayed #{names.size} proofs and checked both reference numerators in #{elapsed.round(3)} s"
end
