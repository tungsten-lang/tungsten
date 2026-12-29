# frozen_string_literal: true

# End-to-end checks. A successful CLI run must emit independently
# replayable Satori source. A failed run must emit no theorem.
require "open3"
require "rbconfig"
require "tmpdir"

ROOT = File.expand_path("../../..", __dir__)
DRIVER = File.join(ROOT, "bits/tungsten-arithmetic-geometry/examples/wire_order.rb")
SATORI = File.join(ROOT, "bits/tungsten-satori/bin/satori")

def run_query(*args, status: 0)
  output, errors, result = Open3.capture3(RbConfig.ruby, DRIVER, *args)
  raise "#{args.inspect} failed\n#{errors}" unless result.exitstatus == status
  raise "Spurious theorem for #{args.inspect}" if status != 0 && !output.empty?
  output
end

def replay(dir, name, source, valid: true)
  path = File.join(dir, "#{name}.sat")
  File.write(path, source)
  output, status = Open3.capture2e({ "SATORI_ROOT" => ROOT, "SATORI_GC" => "1" },
                                 SATORI, "check", path, chdir: ROOT)
  raise "#{name} unexpected result\n#{output}" unless status.success? == valid
  raise "Wrong failure\n#{output}" unless valid || output.include?("(theorem wire_query.result)")
end

Dir.mktmpdir("wire-test") do |dir|
  cubic = run_query("1", "0,0,24", "0,16,0,9", "0")
  raise cubic unless cubic.include?(" : db.oldBelow 1 (db.wire_sum [0,0,24]) (db.wire_sum [0,16,0,9])")
  replay(dir, "cubic", cubic)

  left, right = "0,0,5", "0,3,0,2"
  run_query("1", left, right, "1", status: 2)
  counter = run_query("1", left, right, "2")
  raise counter unless counter.include?(" : ¬db.oldBelow 1") && counter.include?("H db.wire = s*log (5/4)")
  replay(dir, "counter", counter)
  replay(dir, "wrong_rate", counter.gsub("5/4", "3/2"), valid: false)

  scalar = run_query("0", left, right)
  raise scalar unless scalar.include?(" : db.oldBelow 0")
  replay(dir, "scalar", scalar)

  run_query("1", "0,0", right, status: 1)
  run_query("1", left, "1,-2", status: 1)
  run_query("1", "2,", right, status: 1)
  run_query("1", left, right, "-1", status: 1)
end
puts "Wire order CLI and replay checks passed"
