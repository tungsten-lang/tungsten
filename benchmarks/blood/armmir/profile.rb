# frozen_string_literal: true

# Cold, identical, one-method edit, identical. Run from the checkout
# with a release compiler installed. The only edit is in a private copy.
require "csv"
require "fileutils"
require "open3"
require "digest"

root = File.expand_path("../../..", __dir__)
work = File.expand_path(ARGV.fetch(0))
abort "use a fresh directory" if File.exist?(work)
FileUtils.mkdir_p(work)
Dir.chdir(work)
FileUtils.cp_r(File.join(root, "compiler"), ".")
%w[data core runtime languages bits bin].each { |name| FileUtils.ln_s(File.join(root, name), name) }
env = { "TUNGSTEN_ROOT" => nil, "TUNGSTEN_BACKEND" => "cinder", "TUNGSTEN_CACHE_DIR" => "#{work}/cache",
        "TUNGSTEN_INCREMENTAL" => "1", "CINDER_PROFILE" => "1", "TUNGSTEN_CACHE_TIMINGS" => "1",
        "TUNGSTEN_LL_DIR" => "#{work}/ll" }
FileUtils.mkdir_p("ll")
File.write("probe.w", "<< 6 * 7\n")
puts CSV.generate_line(%w[phase wall_ms hash bytes ir_bytes])
%w[cold same edit repeat].each do |phase|
  if phase == "edit"
    file = "compiler/lib/compiler.w"
    source = File.read(file)
    raise "missing one method" unless source.sub!('whole + "." + frac + "s"', 'whole + "." + frac + "S"')
    File.write(file, source)
  end
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  log, status = Open3.capture2e(env, "bin/tungsten-compiler", "compile", "--verbose", "--release", "-o", phase, "compiler/tungsten.w")
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  File.write("#{phase}.log", log)
  abort log.lines.last(8).join unless status.success?
  hash = Digest::SHA256.file(phase).hexdigest
  ll = "ll/tungsten.ll"
  puts CSV.generate_line([phase, (elapsed * 1000).round(1), hash, File.size(phase), File.size?(ll)])
  $stdout.flush
  FileUtils.cp(ll, "#{phase}.ll") if File.file?(ll)
end
%w[cold edit].zip(%w[same repeat]).each do |phase, cached|
  raise "changed cached build" unless FileUtils.compare_file(phase, cached)
  log, status = Open3.capture2e(env, "./#{cached}", "compile", "--verbose", "--emit-ll", "--release", "probe.w")
  File.write("check-#{phase}.log", log)
  expected = phase == "cold" ? "s" : "S"
  raise "stale result for #{phase}" unless status.success? && log.include?("#{expected} TOTAL COMPILE TIME")
end
raise "stale binary" if FileUtils.compare_file("cold", "edit")
