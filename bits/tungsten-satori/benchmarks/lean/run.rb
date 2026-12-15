# frozen_string_literal: true

# Ruby standard library only. Run from any checkout directory.
require "digest"
require "open3"
require "optparse"

ROOT = File.expand_path("../../../..", __dir__)
REVISION = "5045d0056413266e57c625dcd7c365b10e377c52"
ENV["SATORI_ROOT"] = ROOT
satori = File.expand_path("../../bin/satori", __dir__)
tree = lean = nil
$stdout.sync = true
runs = 1
OptionParser.new do |opts|
  opts.banner = "Usage: ruby run.rb [options]"
  opts.on("--satori PATH", "Release Satori executable") { |path| satori = File.expand_path(path) }
  opts.on("--lean-tree PATH", "Audit sources against a Lean checkout") { |path| tree = File.expand_path(path) }
  opts.on("--lean PATH", "Also check and time Lean 4.34.1 (requires --lean-tree)") { |path| lean = path }
  opts.on("--runs N", Integer, "Number of complete passes per engine") { |n| runs = n }
end.parse!
abort "Unexpected arguments or nonpositive run count" unless ARGV.empty? && runs.positive?
abort "Supply --lean-tree with --lean" if lean && !tree
abort "Build the Satori release executable first" unless File.executable?(satori)

def timed(*cmd)
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  output, status = Open3.capture2e(*cmd)
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  abort "#{cmd.last} failed\n#{output}" unless status.success?
  [output, elapsed]
end

if lean
  version = timed(lean, "--version").first
  abort "Wrong Lean version: #{version}" unless version.include?(REVISION)
  puts version
end

cases = File.readlines(File.join(__dir__, "sources.tsv"), chomp: true).drop(1)
paths = cases.map { |line| line.split("\t").first }
if tree
  families = %w[
    tests/elab/grind_cutsat_*.lean tests/elab/*stress*.lean
    tests/elab_bench/*stress*.lean tests/elab_bench/*omega*.lean
  ]
  families.each do |glob|
    actual = Dir.glob(glob, base: tree)
    abort "Incomplete family #{glob}" unless actual.sort == paths.select { |path| File.fnmatch?(glob, path) }.sort
  end
end
controls = 0
recovered = 0
expected = {}
files = cases.map do |line|
  path, digest, list = line.split("\t")
  name = File.basename(path, ".lean")
  sat = File.join(__dir__, "#{name}.sat")
  src = File.read(sat)
  marks = list.split(",")
  abort "Invalid source line in #{name}" unless marks.all? { |mark| mark.match?(/\A[!*]?[1-9]\d*\z/) }
  numbers = marks.map { |mark| Integer(mark.delete_prefix("!").delete_prefix("*")) }
  abort "Duplicate or unordered lines in #{name}" unless numbers == numbers.uniq.sort
  if tree
    upstream = File.join(tree, path)
    abort "Source mismatch for #{path}" unless Digest::SHA256.file(upstream).hexdigest == digest
    sites = []
    File.foreach(upstream).with_index(1) do |row, i|
      sites << i if row.match?(/^(example|lemma|theorem|def test : PartialOrder)\b/)
    end
    abort "Declaration mismatch for #{path}" unless sites == numbers
  end
  names = numbers.map { |n| "#{name}_#{n}" }
  recovered += marks.count { |mark| mark.start_with?("*") }
  controls += marks.count { |mark| mark.start_with?("!") }
  flipped = marks.zip(names).filter_map { |mark, id| id if mark.start_with?("!") }
  abort "Counterexample mismatch for #{name}" unless src.scan(/^\+ (\w+) : ¬ \(∀ /).flatten == flipped
  expected[sat] = names
  sat
end
bundle = File.join(__dir__, "all.sat")
shared = [bundle, File.join(__dir__, "lean_integer.sat"), File.join(__dir__, "lean_payload.sat")]
all = files + shared
abort "File inventory mismatch" unless all.sort == Dir.glob(File.join(__dir__, "*.sat")).sort
all.each do |path|
  abort "Unexpected admission in #{path}" if File.read(path).match?(/^\s*(?:axiom|opaque)\b|\b(?:sorry|admit)\b/)
end
puts "#{files.size} files, #{expected.values.sum(&:size)} cases, " \
     "including #{controls} checked counterexamples and #{recovered} additional proofs"

def verify(output, names)
  checked = output.scan(/^✓ (\w+_\d+) :/).flatten
  unless checked == names
    i = (0...[checked.size, names.size].max).find { |k| checked[k] != names[k] }
    abort "Expected #{names[i].inspect}, got #{checked[i].inspect} at case #{i + 1}"
  end
  tags = output.scan(/   \[([^\]\n]+)\]$/).flatten.flat_map { |group| group.split(", ") }
  unknown = tags.uniq - %w[oracle:arith oracle:ring]
  abort "Unexpected trust tags #{unknown.inspect}" unless unknown.empty?
end

samples = { "Satori batch" => [] }
samples.merge!("Satori per file" => [], "Lean per file" => []) if lean
runs.times do |i|
  output, elapsed = timed(satori, "check", "--no-cache", bundle)
  verify(output, expected.values.flatten)
  samples["Satori batch"] << elapsed
  if lean
    totals = [0.0, 0.0]
    files.each_with_index do |sat, j|
      # Alternate launch order to avoid consistently favoring one engine.
      [0, 1].rotate((i + j) % 2).each do |engine|
        if engine.zero?
          out, seconds = timed(satori, "check", "--no-cache", sat)
          verify(out, expected.fetch(sat))
        else
          # Match big_omega_MT.lean.init.sh in the pinned suite.
          flags = paths[j].end_with?("/big_omega_MT.lean") ? ["-Dinternal.cmdlineSnapshots=false"] : []
          _, seconds = timed(lean, *flags, File.join(tree, paths[j]))
        end
        totals[engine] += seconds
      end
    end
    samples["Satori per file"] << totals[0]
    samples["Lean per file"] << totals[1]
  end
  puts "Pass #{i + 1}  " + samples.map { |name, xs| format("%s %.3f s", name, xs.last) }.join("  ")
end
samples.each do |name, xs|
  mid = xs.sort
  puts format("%s median %.3f s", name, (mid[(runs - 1) / 2] + mid[runs / 2]) / 2)
end
