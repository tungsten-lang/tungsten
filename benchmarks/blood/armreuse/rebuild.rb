# frozen_string_literal: true

# Run after ../armmir/profile.rb. In each round use the same edited compiler
# IR, runtime and output name. Fresh directories rule out exact object hits.
require "csv"
require "digest"
require "fileutils"
require "open3"
require "tmpdir"

root = File.expand_path("../../..", __dir__)
profile = File.expand_path(ARGV.fetch(0))
cc = File.join(root, "bits/tungsten-cinder/bin/cinder")
rounds = Integer(ARGV.fetch(1, 8))
puts CSV.generate_line(%w[round mode wall_ms workers_ms build_bytes_ms link_ms compiled emitted reused available built object executable])
$stdout.sync = true
Dir.mktmpdir("edit") do |tmp|
  out = File.join(tmp, "compiler")
  # A direct link can pick a different archive from the frontend. Keep
  # just the runtime built during untimed preparation across repetitions.
  runtime = Dir.glob("#{profile}/cache/{runtime-*.a,cinder-rt-*.o}")
  rounds.times do |i|
    reference = nil
    order = %w[full reuse].rotate(i)
    order.each do |mode|
      Dir.mktmpdir("cache", tmp) do |cache|
        runtime.each { |file| FileUtils.cp(file, cache) }
        env = { "TUNGSTEN_ROOT" => root, "TUNGSTEN_CACHE_DIR" => cache, "CINDER_PROFILE" => "1",
                "TUNGSTEN_INCREMENTAL" => "1", "TUNGSTEN_SHARD_CACHE" => "1", "CINDER_KEEP_OBJ" => "1",
                "CINDER_FUNCTION_CACHE" => mode == "reuse" ? "1" : "0" }
        %w[cold edit].each do |src|
          start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          log, status = Open3.capture2e(env, cc, "compile", "--lto", "-mcpu=native", "--no-debug", "-O3",
                                      "-o", out, "#{profile}/#{src}.ll")
          elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
          raise log unless status.success?
          if src == "cold"
            Dir.glob("#{cache}/{runtime-*.a,cinder-rt-*.o}").each do |file|
              next if runtime.any? { |old| File.basename(file) == File.basename(old) }

              saved = File.join(tmp, File.basename(file))
              FileUtils.cp(file, saved)
              runtime << saved
            end
            next
          end

          app = log.split("[cinder-profile] workers: ").last
          workers, total = app.match(/compiled=(\d+) of (\d+)/).captures.map(&:to_i)
          timings = %w[wall_ms build_bytes link_sign].map { |key| Integer(app[/\b#{key}=(\d+)/, 1]) }
          hits = app[/function cache: .*/].to_s.scan(/\d+/).map(&:to_i)
          hits = [0, 0, workers] if mode == "full"
          raise "missing recomputation evidence" unless hits.size == 3 && hits.first + workers == total
          raise "no reuse" if mode == "reuse" && (hits.first.zero? || workers.zero?)

          hashes = ["#{out}.cinder.o", out].map { |file| Digest::SHA256.file(file).hexdigest }
          reference ||= hashes
          raise "different build" unless reference == hashes

          puts CSV.generate_line([i + 1, mode, (elapsed * 1000).round(2), *timings, workers, total, *hits, *hashes])
        end
      end
    end
  end
end
