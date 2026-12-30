# frozen_string_literal: true

# Exercise the release drivers and their caches on the measured target.
# Run after benchmarks/blood/build.rb has generated match.w.
require "open3"
require "tmpdir"

abort "requires Apple M3 Max" unless RUBY_PLATFORM.include?("darwin") &&
                                      Open3.capture2("sysctl", "-n", "machdep.cpu.brand_string").first.strip == "Apple M3 Max"

root = File.expand_path("../../..", __dir__)
compiler = File.join(root, "bin/tungsten")
source = File.join(root, "build/blood/match.w")
abort "generate build/blood/match.w first" unless File.file?(source)

Dir.mktmpdir("loop-profile") do |dir|
  exe = File.join(dir, "match")
  # Bypass the front-end binary cache. Keep Cinder's runtime and LTO
  # object caches warm across all three compiles.
  env = { "TUNGSTEN_INCREMENTAL" => "0", "TUNGSTEN_CACHE_DIR" => File.join(root, "build/blood/compile"),
          "TUNGSTEN_LL_DIR" => dir, "TUNGSTEN_MARCH_ARGS" => nil, "TUNGSTEN_CLANG_OPT" => nil }
  env["TUNGSTEN_BACKEND"] = "clang"
  override = "-O3 -falign-loops=4"
  [["--native", "-O3 -falign-loops=8"], ["--cpu=apple-m3", "-O3"], ["-O2", "-O2"],
   ["--native", override, override]].each do |flag, expected, opt|
    args = [compiler, "--release", flag, "--print-passes", "-o", exe, source]
    log, status = Open3.capture2e(env.merge("TUNGSTEN_CLANG_OPT" => opt), *args)
    raise log unless status.success? && log.include?("[tungsten:clang] opt=#{expected} debug=false")
  end

  env["TUNGSTEN_BACKEND"] = "cinder"
  env["CINDER_TUNE_FILE"] = File.join(dir, "profile.tune")
  builds = [8, 4, 8].map do |alignment|
    File.write(env["CINDER_TUNE_FILE"], "macho-text-align=16\nmacho-loop-align=#{alignment}\n")
    log, status = Open3.capture2e(env, compiler, "--release", "--native", "-o", exe, source)
    raise log unless status.success?

    [File.binread(File.join(dir, "match.ll")), File.binread(exe)]
  end
  raise "alignment changed input IR" unless builds.map(&:first).uniq.one?
  raise "reused code from a different profile" if builds[0].last == builds[1].last
  raise "failed to reproduce the first binary" unless builds.first == builds.last
end
puts "PASS Clang loop policy and Cinder cache switching"
