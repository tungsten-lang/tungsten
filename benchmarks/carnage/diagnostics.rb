# frozen_string_literal: true

# Attribute startup vs check work using the same inputs, with a separate
# control that supplies the exact compiler automatically chosen on this host.
require_relative "feedback"

before = ENV.fetch("BASELINE", "#{ROOT}/build/carnage/baseline/bin/tungsten")
cc, status = Open3.capture2("#{ROOT}/bin/commands/toolchain.sh", "cc")
raise "no host compiler" unless status.success?
cc = cc.strip
warn "Host compiler #{cc}"
puts ["scenario", "tool", "mode", "median_ms", *(1..SAMPLES).map { |i| "ms#{i}" }].join("\t")
Dir.mktmpdir("feedback-diag-") do |dir|
  Dir.chdir(dir) do
    expected = File.absolute_path("expected")
    fixture("tungsten", expected)
    File.write(expected, "121")
    env = { "TUNGSTEN_CACHE_DIR" => "#{dir}/compile" }
    cases = %w[before before-cc after after-cc disabled disabled-cc direct]
    timings = Hash.new { |h, k| h[k] = [] }
    (SAMPLES + 2).times do |i|
      cases.rotate(i).each do |name|
        config = env.dup
        w = name.start_with?("before") ? before : W
        config["TUNGSTEN_CC"] = cc if name.end_with?("-cc")
        config["TUNGSTEN_CHECK_CACHE"] = "0" if name.start_with?("disabled")
        if name == "direct"
          w = "#{ROOT}/bin/tungsten-compiler"
          config["TUNGSTEN_ROOT"] = ROOT
        end
        ms, out, err = timed("tungsten", [config, w, "--release", "-c", "report.w"])
        raise [name, out, err].inspect unless out.strip == "200 OK"
        timings[name] << ms.round(3) if i >= 2
      end
    end
    timings.each { |name, times| row("unchanged", "tungsten", name, times) }
    config = env.merge("CINDER_PROFILE" => "1", "TUNGSTEN_CACHE_TIMINGS" => "1")
    cmd = [config, W, "--release", "-v", "test.w"]
    timed("tungsten", cmd)
    edit("tungsten", 101)
    File.write(expected, "122")
    ms, out, err = timed("tungsten", cmd)
    raise out unless out.lines.map(&:strip).include?("249")
    warn "Edited oracle native process #{ms.round(3)} ms"
    warn (out + err).lines.grep(/^\s*[\d.]+s |cache:|cinder codegen|^ *\d+ functions/).join
  end
end
