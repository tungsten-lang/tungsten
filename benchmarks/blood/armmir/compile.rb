# frozen_string_literal: true

# Isolate Cinder object production, including parsing and optimization.
# Both settings see the same saved self-compile, with shard reuse disabled.
require "csv"
require "digest"
require "open3"
require "tmpdir"

root = File.expand_path("../../..", __dir__)
compiler = File.join(root, "bits/tungsten-cinder/bin/cinder")
source = File.expand_path(ARGV.fetch(0))
env = { "TUNGSTEN_ROOT" => root, "TUNGSTEN_SHARD_CACHE" => "0", "CINDER_PROFILE" => "1" }
fixed = {}
puts CSV.generate_line(%w[round setting wall_ms workers compiled worker_wall_ms ir_parse ir_opt a64_codegen bytes object_sha256])
Dir.mktmpdir("tungsten-compiler-") do |dir|
  output = File.join(dir, "compiler.o")
  (0..8).each do |round|
    %w[off on].rotate(round).each do |setting|
      flag = setting == "on" ? "-fmachine-ir" : "-fno-machine-ir"
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      text, status = Open3.capture2e(env, compiler, "compile", "-mcpu=native", "-O3", "--no-debug", "-c",
                                    flag, source, "-o", output)
      elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000
      abort text unless status.success?
      workers = text.scan(/workers: n=(\d+) compiled=(\d+) of \d+ wall_ms=(\d+)/).last
      times = text.scan(/ir_parse=(\d+) ir_opt=(\d+) a64_codegen=(\d+)/).last
      raise "missing profile" unless workers && times
      hash = Digest::SHA256.file(output).hexdigest
      fixed[setting] ||= hash
      raise "nondeterministic object" if fixed[setting] != hash
      next if round.zero?

      puts CSV.generate_line([round, setting, elapsed.round(1), *workers, *times, File.size(output), hash])
    end
  end
end
