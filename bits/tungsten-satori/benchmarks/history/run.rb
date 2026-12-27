# frozen_string_literal: true

# A separate process for each theorem prevents earlier answers entering
# a later search. Only a successful uncached audit earns credit.
require "open3"
require "tmpdir"

ENV["SATORI_ROOT"] = File.expand_path("../../../..", __dir__)
ENV["SATORI_GC"] = "1"
ENV["TUNGSTEN_MEMORY_LIMIT"] ||= "1800M"
extended = ARGV.delete("--with-descent")
abort "usage: ruby run.rb [--with-descent] SATORI" unless ARGV.size == 1 && File.executable?(ARGV.first)
binary = File.expand_path(ARGV.first)
$stdout.sync = true

def run(*args)
  out, err, status = Open3.capture3(*args)
  abort "unexpected exit #{status}\n#{err}\n#{out}" unless [0, 1].include?(status.exitstatus)
  [status.success?, out]
end

def audit(binary, path, name, text)
  File.write(path, text)
  ok, log = run(binary, "--audit", "--no-cache", path)
  if ok
    line = log.lines.find { |s| s.start_with?("✓ #{name} :") }
    abort log unless line
    tags = line.chomp.split("   [", 2).last if line.include?("   [")
    if tags
      abort log unless tags.end_with?("]") && (tags.chop.split(", ") - %w[oracle:arith oracle:ring oracle:sat]).empty?
    end
    return true
  end
  return false if log.include?("(theorem #{name}):") && log.include?("auto failed")
  abort log
end

def solve(binary, path, name, src)
  return "auto" if audit(binary, path, name, src + "  auto\n")

  File.write(path, src)
  ok, proof = run(binary, "prove", path)
  if ok
    abort proof unless proof.start_with?(src) && audit(binary, path, name, proof)
    return "discovery"
  end
  abort proof unless proof.strip == "-- prove: open goals: #{name}"
  nil
end

groups = {}
names = {}
Dir.mktmpdir("satori-history") do |dir|
  path = File.join(dir, "one.sat")
  Dir[File.join(__dir__, "*.sat")].sort.each do |file|
    group = File.basename(file, ".sat")
    counts = groups[group] = Hash.new(0)
    File.read(file).strip.split(/\n\n+/).each do |statement|
      name = statement[/\A\+ (hist\.\w+) /, 1]
      unless name && !names[name] && !statement.include?(":=") && statement.lines.drop(1).all? { |l| l.start_with?("    ") }
        abort "invalid statement #{statement}"
      end
      names[name] = true
      src = statement + "\n"
      result = solve(binary, path, name, src)
      libraries = extended ? %w[recurrence pythagorean] : %w[recurrence]
      libraries.each do |library|
        break if result
        attempt = solve(binary, path, name, "import #{library}\n" + src)
        result = "#{library}+#{attempt}" if attempt
      end
      result ||= "open"
      counts[result] += 1
      puts [group, name, result].join("\t")
    end
  end
end
abort "expected 100 distinct problems" unless names.size == 100
groups["total"] = groups.values.reduce(Hash.new(0)) { |a, b| a.merge(b) { |_, x, y| x + y } }
groups.each do |name, counts|
  extra = extended ? "#{counts['pythagorean+auto']} pythagorean+auto  #{counts['pythagorean+discovery']} pythagorean+discovery  " : ""
  warn "#{name}  #{counts['auto']} auto  #{counts['discovery']} additional discovery  " \
       "#{counts['recurrence+auto']} recurrence+auto  #{counts['recurrence+discovery']} recurrence+discovery  #{extra}#{counts['open']} open"
end
