# frozen_string_literal: true

# Collect diagnostic samples separately from the paired timings. Only attach
# to a child launched here, with an unmodified, already built release binary.
require "csv"
require "open3"
require "fileutils"

def operands(op, bits, width)
  rng = Random.new(107 + bits)
  xs = Array.new(4) { (3 << (bits - 2)) | rng.rand(1 << (bits - 2)) }
  y = (2 << (width - 2)) | rng.rand(1 << (width - 2)) | 1
  [op, y, *xs].map(&:to_s)
end

def sample(path, args, report)
  output = "#{report}.out"
  pid = Process.spawn(path, *args, out: output, err: :out)
  begin
    log, status = Open3.capture2e("/usr/bin/sample", pid.to_s, "1", "1", "-mayDie", "-file", report)
  ensure
    _, child = Process.wait2(pid)
  end
  raise "#{path} #{args.first} failed" unless child.success?
  warn "#{report} had no sample report. #{log.lines.last&.strip}" unless status.success? && File.size?(report)
  Integer(File.read(output).split.fetch(-1))
end

release, dir = ARGV
abort "supply a release directory and an empty directory for profiles" unless dir
FileUtils.mkdir_p(dir)
rows = CSV.read(File.join(__dir__, "results.csv"), headers: true)
scale = Integer(ENV.fetch("SAMPLE_SCALE", 1))
cases = {}
rows.group_by { |r| r.fetch("case") }.each do |label, group|
  if label.include?("-")
    op, x, y = label.split("-")
    op, *args = operands(op, Integer(x), Integer(y))
    ns = group.map { |r| r["w_ns"].to_f / r["iterations"].to_i }.sort.fetch(group.size / 2)
    n = [(scale * 160_000_000 / ns).ceil, scale * 48_000_000].min
    cases[label] = ["", [op, ((n + 3) & -4).to_s, *args]]
  else
    n = { "recursion" => 40, "dot" => 110_000, "scan" => 30_000, "gather" => 160_000_000,
          "update" => 150_000_000, "sieve" => 22_000_000, "bits" => 100_000_000,
          "map" => 70_000_000, "idiv" => 80_000_000, "lcg" => 140_000_000,
          "bytes" => 880_000, "buffer" => 880_000, "collatz" => 1_500_000, "render" => 6_000_000 }[label]
    n *= scale if n && !%w[recursion sieve].include?(label)
    n = 45_000_000 if label == "sieve" && scale > 1
    cases[label] = ["", [label, n.to_s, "131", "a" * 8192]] if n
  end
end
%w[mono alternating call closed capture select dense table sparse].each do |kind|
  cases[kind] = ["flow", [kind, (120_000_000 * scale).to_s, "7429"]]
end
$stdout.sync = true
cases.each do |label, (folder, args)|
  next if ENV["PROFILE_ONLY"] && !Regexp.new(ENV["PROFILE_ONLY"]).match?(label)

  names = folder.empty? ? %w[w llvm] : %w[cinder clang]
  answers = names.map do |name|
    report = File.join(dir, "#{label}-#{name}.txt")
    sample(File.join(release, folder, name), args, report)
  end
  raise "answer mismatch #{label}" unless answers.uniq.one?

  puts CSV.generate_line([label, args[1], answers.first])
end
