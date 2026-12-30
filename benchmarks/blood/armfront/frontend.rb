# frozen_string_literal: true

# Compare complete and dependency-aware WIRE misses on distinct edits to a
# private copy of the compiler. No backend or link time is included.
require "csv"
require "fileutils"
require "digest"
require "open3"

root = File.expand_path("../../..", __dir__)
dir = File.expand_path(ARGV.fetch(0))
abort "Pass an unused working directory" if File.exist?(dir)
FileUtils.mkdir_p(dir)
Dir.chdir(dir)
FileUtils.cp_r(File.join(root, "compiler"), ".")
%w[bin runtime core data bits languages].each { |name| FileUtils.ln_s(File.join(root, name), name) }
file = "compiler/lib/compiler.w"
source = File.read(file)
template = 'whole + "." + frac + "s"'
raise "fmt_elapsed changed" unless source.include?(template)
puts CSV.generate_line(%w[edit mode order wall_ms lowering_ms restored_functions files ir_sha256 sidemap_sha256])
modes = %w[whole resume]
%w[cold seed A B C D E F].each_with_index do |revision, i|
  File.write(file, source.sub(template, template.sub('"s"', %("#{revision}")))) if i >= 2
  pair = modes.rotate(i % 2).map.with_index do |mode, index|
    env = { "TUNGSTEN_ROOT" => nil, "TUNGSTEN_BACKEND" => "cinder", "TUNGSTEN_INCREMENTAL" => "0",
            "TUNGSTEN_LIBRARY_PREFIX_CACHE" => mode == "resume" ? "1" : "0", "TUNGSTEN_LIBRARY_WIRE_CACHE" => "1",
            "TUNGSTEN_LL_PATH" => "#{dir}/result.ll", "TUNGSTEN_CACHE_DIR" => "#{dir}/#{mode}" }
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    log, status = Open3.capture2e(env, "bin/tungsten-compiler", "compile", "--verbose", "--release",
                                "--emit-ll", "-o", "result", "compiler/tungsten.w")
    wall = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
    File.write("#{revision}-#{mode}.log", log)
    abort log.lines.last(12).join unless status.success?
    timing = Float(log.scan(/([\d.]+)s lowering to wire/).last.fetch(0))
    count, files = log.scan(/resumed (\d+) functions from (\d+) files/).last
    if i >= 2
      raise "wanted a WIRE miss" unless log.include?("library WIRE cache: miss ")
      raise "unexpected reuse" unless (mode == "resume") == !count.nil?
    end
    hashes = %w[ll sidemap].map { |suffix| Digest::SHA256.file("result.#{suffix}").hexdigest }
    puts CSV.generate_line([revision, mode, index + 1, (1000 * wall).round(1), (1000 * timing).round, count.to_i, files.to_i, *hashes])
    $stdout.flush
    hashes
  end
  raise "IR or symbol map mismatch on #{revision}" unless pair.uniq.one?
end
